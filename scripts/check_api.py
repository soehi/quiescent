#!/usr/bin/env python3
"""Verify the public API of `soehi/quiescent/src` against a committed baseline.

The public surface is defined by `src/pkg.generated.mbti`, which `moon info`
regenerates from the source.  The committed baseline in `docs/api-baseline.txt`
is a normalized copy of that output, so any added, removed, or changed public
declaration (including a signature change) fails the check.

Usage:
    python -I -B scripts/check_api.py --check
    python -I -B scripts/check_api.py --update
    python -I -B scripts/check_api.py --check --baseline PATH
    python -I -B scripts/check_api.py --check --skip-generate

Exit codes:
    0  API matches the baseline (or the baseline was updated successfully)
    1  API drift: the generated surface differs from the baseline
    2  operational error (missing toolchain, missing baseline, bad path)
"""

from __future__ import annotations

import argparse
import difflib
import shutil
import subprocess
import sys
from pathlib import Path

MOON_MOD = "moon.mod"
PACKAGE_MARKER = 'package "soehi/quiescent/src"'
GENERATED_RELATIVE = Path("src") / "pkg.generated.mbti"
DEFAULT_BASELINE_RELATIVE = Path("docs") / "api-baseline.txt"

EXIT_OK = 0
EXIT_DRIFT = 1
EXIT_ERROR = 2


def find_repo_root(start: Path) -> Path:
    """Locate the repository root that owns this script."""
    for candidate in (start, *start.parents):
        if (candidate / MOON_MOD).is_file() and (candidate / "src").is_dir():
            return candidate
    raise RuntimeError(f"cannot locate repository root (looking for {MOON_MOD}) from {start}")


def normalize(text: str) -> str:
    """Normalize newlines, trailing whitespace, and the final newline."""
    lines = text.replace("\r\n", "\n").replace("\r", "\n").split("\n")
    lines = [line.rstrip() for line in lines]
    while lines and not lines[0]:
        lines.pop(0)
    while lines and not lines[-1]:
        lines.pop()
    return "\n".join(lines) + "\n"


def generate_interface(root: Path) -> str:
    """Run `moon info` at the repository root and return the generated mbti."""
    moon = shutil.which("moon")
    if moon is None:
        raise RuntimeError(
            "`moon` was not found on PATH; install MoonBit or run `moon info` "
            "yourself and pass --skip-generate"
        )
    result = subprocess.run(
        [moon, "info"],
        cwd=root,
        check=False,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=True,
        encoding="utf-8",
        errors="replace",
    )
    if result.returncode != 0:
        raise RuntimeError(
            "`moon info` failed with exit code "
            f"{result.returncode}\n{result.stdout}{result.stderr}"
        )
    generated = root / GENERATED_RELATIVE
    if not generated.is_file():
        raise RuntimeError(f"`moon info` did not produce {generated}")
    text = generated.read_text(encoding="utf-8")
    if PACKAGE_MARKER not in text:
        raise RuntimeError(
            f"{generated} does not declare {PACKAGE_MARKER}; "
            "refusing to compare an unexpected package"
        )
    return text


def split_lines(text: str) -> list[str]:
    return text.splitlines()


def describe_drift(expected: str, actual: str, baseline_path: Path) -> tuple[list[str], int, int]:
    """Build a readable unified diff plus added/removed line counts."""
    expected_lines = split_lines(expected)
    actual_lines = split_lines(actual)
    diff = list(
        difflib.unified_diff(
            expected_lines,
            actual_lines,
            fromfile=f"baseline: {baseline_path}",
            tofile="current: moon info (soehi/quiescent/src)",
            lineterm="",
        )
    )
    added = removed = 0
    matcher = difflib.SequenceMatcher(None, expected_lines, actual_lines, autojunk=False)
    for tag, i1, i2, j1, j2 in matcher.get_opcodes():
        if tag in ("replace", "delete"):
            removed += i2 - i1
        if tag in ("replace", "insert"):
            added += j2 - j1
    return diff, added, removed


def resolve_baseline(root: Path, value: str | None) -> Path:
    if value is None:
        return root / DEFAULT_BASELINE_RELATIVE
    path = Path(value)
    if not path.is_absolute():
        path = Path.cwd() / path
    return path.resolve()


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description="Check or update the public API baseline for soehi/quiescent/src.",
    )
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument(
        "--check",
        action="store_true",
        help="compare the generated API with the baseline (default)",
    )
    mode.add_argument(
        "--update",
        action="store_true",
        help="rewrite the baseline from the current generated API",
    )
    parser.add_argument(
        "--baseline",
        metavar="PATH",
        default=None,
        help=(
            "baseline file to compare against or update "
            "(default: docs/api-baseline.txt in the repository root)"
        ),
    )
    parser.add_argument(
        "--skip-generate",
        action="store_true",
        help="use the existing src/pkg.generated.mbti instead of running `moon info`",
    )
    args = parser.parse_args(argv)

    try:
        root = find_repo_root(Path(__file__).resolve().parent)
    except RuntimeError as error:
        print(f"error: {error}", file=sys.stderr)
        return EXIT_ERROR

    baseline_path = resolve_baseline(root, args.baseline)

    try:
        if args.skip_generate:
            generated_path = root / GENERATED_RELATIVE
            if not generated_path.is_file():
                raise RuntimeError(
                    f"{generated_path} is missing; run `moon info` or drop --skip-generate"
                )
            current = generated_path.read_text(encoding="utf-8")
        else:
            current = generate_interface(root)
    except RuntimeError as error:
        print(f"error: {error}", file=sys.stderr)
        return EXIT_ERROR

    current = normalize(current)

    if args.update:
        try:
            baseline_path.parent.mkdir(parents=True, exist_ok=True)
            baseline_path.write_bytes(current.encode("utf-8"))
        except OSError as error:
            print(f"error: cannot write baseline {baseline_path}: {error}", file=sys.stderr)
            return EXIT_ERROR
        print(f"updated API baseline: {baseline_path}")
        return EXIT_OK

    if not baseline_path.is_file():
        print(f"error: API baseline not found: {baseline_path}", file=sys.stderr)
        print(
            "hint: create it with `python -I -B scripts/check_api.py --update`",
            file=sys.stderr,
        )
        return EXIT_ERROR

    try:
        expected = normalize(baseline_path.read_text(encoding="utf-8"))
    except OSError as error:
        print(f"error: cannot read baseline {baseline_path}: {error}", file=sys.stderr)
        return EXIT_ERROR

    if expected == current:
        print(
            "API baseline OK: "
            f"{len(split_lines(current))} lines match {baseline_path}"
        )
        return EXIT_OK

    diff, added, removed = describe_drift(expected, current, baseline_path)
    print(
        "API baseline mismatch: public API drift detected "
        f"({added} added / {removed} removed or changed lines).",
        file=sys.stderr,
    )
    print("", file=sys.stderr)
    for line in diff:
        print(line, file=sys.stderr)
    print("", file=sys.stderr)
    print(
        "If the change is intentional, update the baseline with "
        "`python -I -B scripts/check_api.py --update` and record it in CHANGELOG.md.",
        file=sys.stderr,
    )
    return EXIT_DRIFT


if __name__ == "__main__":
    sys.exit(main())
