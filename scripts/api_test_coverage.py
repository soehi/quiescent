#!/usr/bin/env python3
"""Check that every public symbol in the API baseline is referenced by a test.

The public surface is read from ``docs/api-baseline.txt`` (a normalized copy of
``src/pkg.generated.mbti``).  Test references are read from the test sources
``<tests>/*_test.mbt`` (blackbox tests) and ``<tests>/*_wbtest.mbt`` (whitebox
tests).  Only these two suffixes are inspected; source files are never counted
as test evidence, and the baseline is never rewritten.

Usage:
    python -I -B scripts/api_test_coverage.py
    python -I -B scripts/api_test_coverage.py --baseline docs/api-baseline.txt --tests src
    python -I -B scripts/api_test_coverage.py --tests src --docs docs/api-coverage.md
    python -I -B scripts/api_test_coverage.py --tests src --json

Exit codes:
    0  every public symbol is referenced by at least one test
    1  at least one public symbol is unreferenced (the missing ones are listed)
    2  operational error (bad path, malformed baseline, no test files, ...)

Coverage rules (deliberately literal; no fuzzy or empty matches)
------------------------------------------------------------------
1. ``pub fn NAME(...)`` (a top-level value) is covered when ``NAME`` occurs in
   test code as a complete identifier.  The match is bounded by
   ``[A-Za-z0-9_]`` on both sides, so ``solve`` matches ``solve(...)`` and
   ``@src.solve`` but never ``solve_with_proof`` or ``solver_solve``.
2. ``pub fn Type::member(...)`` (a method) is covered when ``member`` occurs as
   a complete identifier in test code.  As specified, methods are matched by
   their member name, not by the receiver expression.  The display name keeps
   the ``Type::`` qualifier.  When a top-level function and a method share a
   member name (for example ``solve`` and ``Solver::solve``), any complete
   occurrence covers both; this is inherent to name-based matching.
3. ``pub struct NAME``, ``pub enum NAME`` and ``pub suberror NAME`` are covered
   when the type name ``NAME`` occurs as a complete identifier in test code,
   e.g. ``@src.Literal`` or ``Array[Clause]``.
4. A struct's fields are not separate symbols: a reference to the struct type
   covers all of its fields.  Enum variants and suberror payloads are likewise
   not separate symbols.  Fields, variants and closing braces inside a
   declaration body are skipped while parsing the baseline.
5. The following baseline content is ignored: the ``// Generated using``
   header, the ``package`` line, the ``import`` block, ``#derive(...)``
   attributes, comments (including ``// private fields``), and the empty
   ``// Type aliases`` / ``// Traits`` sections.  An unrecognized top-level
   ``pub`` declaration is treated as an operational error instead of being
   silently dropped, so the checker cannot under-report symbols.
6. Test comments (``// ...``) and string literals are blanked before matching.
   A symbol named only in prose or in a test title therefore does not count
   as a reference.
7. Matching is case-sensitive and never uses an empty pattern or a substring
   match.  There is no allow-list and no "known missing" exception.
"""

from __future__ import annotations

import argparse
import json
import re
import sys
from dataclasses import dataclass, field
from pathlib import Path

MOON_MOD = "moon.mod"
DEFAULT_BASELINE_RELATIVE = Path("docs") / "api-baseline.txt"
DEFAULT_TESTS_RELATIVE = Path("src")
DEFAULT_DOCS_RELATIVE = Path("docs") / "api-coverage.md"

TEST_SUFFIXES = ("_test.mbt", "_wbtest.mbt")

EXIT_OK = 0
EXIT_MISSING = 1
EXIT_ERROR = 2

KIND_ORDER = ("function", "method", "struct", "enum", "suberror")
KIND_LABELS = {
    "function": "Functions",
    "method": "Methods",
    "struct": "Structs",
    "enum": "Enums",
    "suberror": "Suberrors",
}
TYPE_KINDS = frozenset({"struct", "enum", "suberror"})
IDENTIFIER = r"[A-Za-z_][A-Za-z0-9_]*"
IDENT_BOUNDARY = r"[A-Za-z0-9_]"


class CoverageError(RuntimeError):
    """Operational error that should exit with status 2."""


@dataclass
class Symbol:
    """One public symbol parsed from the baseline."""

    name: str
    kind: str
    baseline_line: int
    match_name: str
    container: str | None = None
    references: list[tuple[str, int]] = field(default_factory=list)

    @property
    def covered(self) -> bool:
        return bool(self.references)

    def pattern(self) -> re.Pattern[str]:
        return re.compile(
            f"(?<!{IDENT_BOUNDARY}){re.escape(self.match_name)}(?!{IDENT_BOUNDARY})"
        )

    def to_json(self) -> dict:
        return {
            "name": self.name,
            "kind": self.kind,
            "container": self.container,
            "baseline_line": self.baseline_line,
            "covered": self.covered,
            "reference_count": len(self.references),
            "references": [
                {"file": path, "line": line} for path, line in self.references
            ],
        }


def find_repo_root(start: Path) -> Path:
    """Locate the repository root that owns this script."""
    for candidate in (start, *start.parents):
        if (candidate / MOON_MOD).is_file() and (candidate / "src").is_dir():
            return candidate
    raise CoverageError(
        f"cannot locate repository root (looking for {MOON_MOD}) from {start}"
    )


def resolve_path(value: str, root: Path) -> Path:
    path = Path(value)
    if path.is_absolute():
        return path.resolve()
    return (Path.cwd() / path).resolve()


def parse_baseline(text: str) -> list[Symbol]:
    """Parse public declarations from a normalized ``moon info`` baseline."""
    symbols: list[Symbol] = []
    in_import = False

    for lineno, raw in enumerate(text.splitlines(), start=1):
        line = raw.rstrip()
        stripped = line.strip()
        if not stripped:
            continue
        if in_import:
            if stripped == "}":
                in_import = False
            continue
        if stripped.startswith("// Generated using"):
            continue
        if stripped.startswith("package "):
            continue
        if stripped == "import {":
            in_import = True
            continue
        if stripped.startswith("#derive"):
            continue
        if stripped.startswith("//"):
            continue
        # Fields, enum variants and closing braces are indented/standalone and
        # are not symbols of their own.
        if line[0].isspace() or stripped == "}":
            continue

        match = re.match(
            rf"pub\s+suberror\s+({IDENTIFIER})(?:\s|\{{|$)", line
        )
        if match:
            symbols.append(
                Symbol(match.group(1), "suberror", lineno, match.group(1))
            )
            continue

        match = re.match(rf"pub\s+struct\s+({IDENTIFIER})(?:\s|\{{|$)", line)
        if match:
            symbols.append(Symbol(match.group(1), "struct", lineno, match.group(1)))
            continue

        match = re.match(rf"pub\s+enum\s+({IDENTIFIER})(?:\s|\{{|$)", line)
        if match:
            symbols.append(Symbol(match.group(1), "enum", lineno, match.group(1)))
            continue

        match = re.match(r"pub\s+fn\s+([^\s(]+)\s*\(", line)
        if match:
            qualified = match.group(1)
            parts = qualified.split("::")
            if len(parts) not in (1, 2) or not all(
                re.fullmatch(IDENTIFIER, part) for part in parts
            ):
                raise CoverageError(
                    f"malformed function name in baseline at line {lineno}: "
                    f"{qualified!r}"
                )
            if len(parts) == 2:
                container, member = parts
                symbols.append(
                    Symbol(qualified, "method", lineno, member, container)
                )
            else:
                symbols.append(Symbol(qualified, "function", lineno, qualified))
            continue

        raise CoverageError(
            f"unrecognized public declaration in baseline at line {lineno}: {line!r}"
        )

    if not symbols:
        raise CoverageError("baseline contains no public symbols")
    return symbols


def strip_comments_and_strings(line: str) -> str:
    """Blank ``//`` comments and string literals while preserving columns."""
    out: list[str] = []
    index = 0
    length = len(line)
    in_string = False
    while index < length:
        char = line[index]
        if in_string:
            out.append(" ")
            if char == "\\" and index + 1 < length:
                out.append(" ")
                index += 2
                continue
            if char == '"':
                in_string = False
            index += 1
            continue
        if char == '"':
            in_string = True
            out.append(" ")
            index += 1
            continue
        if char == "/" and index + 1 < length and line[index + 1] == "/":
            break
        out.append(char)
        index += 1
    return "".join(out)


def collect_test_files(paths: list[Path]) -> list[Path]:
    """Expand test paths into a sorted, de-duplicated list of test sources."""
    files: list[Path] = []
    for path in paths:
        if path.is_dir():
            for suffix in TEST_SUFFIXES:
                files.extend(sorted(path.glob(f"*{suffix}")))
        elif path.is_file():
            if not path.name.endswith(TEST_SUFFIXES):
                raise CoverageError(
                    f"test path {path} is not a *_test.mbt or *_wbtest.mbt file"
                )
            files.append(path)
        else:
            raise CoverageError(f"test path does not exist: {path}")

    unique: list[Path] = []
    seen: set[str] = set()
    for path in files:
        key = str(path.resolve()).lower()
        if key not in seen:
            seen.add(key)
            unique.append(path.resolve())
    unique.sort(key=lambda item: str(item).lower())
    if not unique:
        raise CoverageError(
            "no test sources found (looked for *_test.mbt and *_wbtest.mbt)"
        )
    return unique


def display_path(path: Path, root: Path) -> str:
    try:
        return path.resolve().relative_to(root).as_posix()
    except ValueError:
        return path.resolve().as_posix()


def scan_tests(
    symbols: list[Symbol], test_files: list[Path], root: Path
) -> list[Path]:
    """Record every complete-identifier reference for each symbol."""
    for symbol in symbols:
        pattern = symbol.pattern()
        for path in test_files:
            try:
                text = path.read_text(encoding="utf-8")
            except OSError as error:
                raise CoverageError(f"cannot read test source {path}: {error}")
            relative = display_path(path, root)
            for lineno, raw in enumerate(text.splitlines(), start=1):
                stripped = strip_comments_and_strings(raw)
                if pattern.search(stripped):
                    symbol.references.append((relative, lineno))
    return test_files


def summarize(symbols: list[Symbol]) -> dict:
    by_kind: dict[str, dict[str, int]] = {}
    for kind in KIND_ORDER:
        members = [symbol for symbol in symbols if symbol.kind == kind]
        if not members:
            continue
        by_kind[kind] = {
            "total": len(members),
            "covered": sum(1 for symbol in members if symbol.covered),
            "missing": sum(1 for symbol in members if not symbol.covered),
        }
    covered = sum(1 for symbol in symbols if symbol.covered)
    return {
        "total": len(symbols),
        "covered": covered,
        "missing": len(symbols) - covered,
        "by_kind": by_kind,
    }


def format_references(symbol: Symbol, limit: int = 3) -> str:
    if not symbol.references:
        return "—"
    shown = [
        f"`{path}:{line}`" for path, line in symbol.references[:limit]
    ]
    text = ", ".join(shown)
    extra = len(symbol.references) - len(shown)
    if extra > 0:
        text += f" (+{extra} more)"
    if symbol.kind in TYPE_KINDS:
        return f"type-level · {text}"
    return text


def render_docs(
    symbols: list[Symbol],
    summary: dict,
    baseline_path: Path,
    test_files: list[Path],
    root: Path,
) -> str:
    lines: list[str] = []
    lines.append("# API test coverage matrix")
    lines.append("")
    lines.append(
        "Generated by `scripts/api_test_coverage.py`; do not edit by hand. "
        "Regenerate with:"
    )
    lines.append("")
    lines.append("```")
    lines.append(
        "python -I -B scripts/api_test_coverage.py "
        "--baseline docs/api-baseline.txt --tests src --docs docs/api-coverage.md"
    )
    lines.append("```")
    lines.append("")
    lines.append(f"- Baseline: `{display_path(baseline_path, root)}`")
    lines.append(f"- Test sources: {len(test_files)} files under `--tests`")
    for path in test_files:
        lines.append(f"  - `{display_path(path, root)}`")
    lines.append(
        f"- Symbols: **{summary['total']}** total, "
        f"**{summary['covered']}** referenced, "
        f"**{summary['missing']}** missing"
    )
    lines.append("")
    lines.append(
        "A function or method is referenced when its name appears as a complete "
        "identifier in test code. A struct, enum, or suberror is referenced when "
        "its type name appears as a complete identifier; struct fields and enum "
        "variants are covered by the type and are not listed separately. "
        "Comments and string literals are ignored."
    )
    lines.append("")
    lines.append(
        "Two consequences of these literal rules are worth calling out. First, "
        "methods are matched by member name, so a member name shared by two "
        "types (for example `new` or `add_clause`) is covered by a call to "
        "either; the reference column is name-level evidence, not "
        "receiver-typed evidence. Second, a type that is only reached through "
        "type inference (for example the return value of a function) is "
        "reported missing even when tests exercise its fields."
    )
    lines.append("")
    lines.append("## Summary by category")
    lines.append("")
    lines.append("| Category | Total | Referenced | Missing |")
    lines.append("| --- | ---: | ---: | ---: |")
    for kind in KIND_ORDER:
        counts = summary["by_kind"].get(kind)
        if counts is None:
            continue
        lines.append(
            f"| {KIND_LABELS[kind]} | {counts['total']} | "
            f"{counts['covered']} | {counts['missing']} |"
        )
    lines.append(
        f"| **Total** | **{summary['total']}** | **{summary['covered']}** | "
        f"**{summary['missing']}** |"
    )
    lines.append("")

    for kind in KIND_ORDER:
        members = [symbol for symbol in symbols if symbol.kind == kind]
        if not members:
            continue
        lines.append(f"## {KIND_LABELS[kind]}")
        lines.append("")
        lines.append("| Symbol | Category | Reference(s) | Status |")
        lines.append("| --- | --- | --- | --- |")
        for symbol in members:
            status = "covered" if symbol.covered else "**MISSING**"
            lines.append(
                f"| `{symbol.name}` | {symbol.kind} | "
                f"{format_references(symbol)} | {status} |"
            )
        lines.append("")

    missing = [symbol for symbol in symbols if not symbol.covered]
    lines.append(f"## Missing ({len(missing)})")
    lines.append("")
    if not missing:
        lines.append("None — every public symbol is referenced by a test.")
    else:
        for symbol in missing:
            lines.append(
                f"- `{symbol.name}` ({symbol.kind}, baseline line "
                f"{symbol.baseline_line})"
            )
    lines.append("")
    return "\n".join(lines)


def build_json(
    symbols: list[Symbol],
    summary: dict,
    baseline_path: Path,
    test_files: list[Path],
    root: Path,
    docs_path: Path | None,
) -> dict:
    return {
        "baseline": display_path(baseline_path, root),
        "tests": [display_path(path, root) for path in test_files],
        "docs": None if docs_path is None else display_path(docs_path, root),
        "summary": summary,
        "missing": [symbol.name for symbol in symbols if not symbol.covered],
        "symbols": [symbol.to_json() for symbol in symbols],
    }


def parse_args(argv: list[str] | None) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description=(
            "Verify that every public symbol in docs/api-baseline.txt is "
            "referenced by at least one MoonBit test."
        )
    )
    parser.add_argument(
        "--baseline",
        metavar="PATH",
        default=None,
        help="API baseline to read (default: docs/api-baseline.txt)",
    )
    parser.add_argument(
        "--tests",
        metavar="PATH",
        nargs="+",
        default=None,
        help=(
            "test directory or test files; directories are scanned for "
            "*_test.mbt and *_wbtest.mbt (default: src)"
        ),
    )
    parser.add_argument(
        "--docs",
        metavar="PATH",
        nargs="?",
        const="",
        default=None,
        help=(
            "write the Markdown coverage matrix "
            "(default path when no value is given: docs/api-coverage.md)"
        ),
    )
    parser.add_argument(
        "--json",
        action="store_true",
        help="emit the full coverage report as JSON on stdout",
    )
    return parser.parse_args(argv)


def main(argv: list[str] | None = None) -> int:
    args = parse_args(argv)

    try:
        root = find_repo_root(Path(__file__).resolve().parent)

        if args.baseline is None:
            baseline_path = (root / DEFAULT_BASELINE_RELATIVE).resolve()
        else:
            baseline_path = resolve_path(args.baseline, root)

        if args.tests is None:
            test_paths = [(root / DEFAULT_TESTS_RELATIVE).resolve()]
        else:
            test_paths = [resolve_path(value, root) for value in args.tests]

        docs_path: Path | None = None
        if args.docs is not None:
            if args.docs == "":
                docs_path = (root / DEFAULT_DOCS_RELATIVE).resolve()
            else:
                docs_path = resolve_path(args.docs, root)

        if not baseline_path.is_file():
            raise CoverageError(f"baseline not found: {baseline_path}")
        try:
            baseline_text = baseline_path.read_text(encoding="utf-8")
        except OSError as error:
            raise CoverageError(f"cannot read baseline {baseline_path}: {error}")

        symbols = parse_baseline(baseline_text)
        test_files = collect_test_files(test_paths)
        scan_tests(symbols, test_files, root)
        summary = summarize(symbols)
    except CoverageError as error:
        print(f"error: {error}", file=sys.stderr)
        return EXIT_ERROR

    if docs_path is not None:
        try:
            docs_path.parent.mkdir(parents=True, exist_ok=True)
            docs_path.write_bytes(
                render_docs(symbols, summary, baseline_path, test_files, root).encode(
                    "utf-8"
                )
            )
        except OSError as error:
            print(f"error: cannot write docs {docs_path}: {error}", file=sys.stderr)
            return EXIT_ERROR

    missing = [symbol for symbol in symbols if not symbol.covered]

    if args.json:
        payload = build_json(
            symbols, summary, baseline_path, test_files, root, docs_path
        )
        print(json.dumps(payload, ensure_ascii=False, indent=2))
    else:
        print(
            "API test coverage: "
            f"{summary['total']} public symbols, "
            f"{summary['covered']} referenced, "
            f"{summary['missing']} missing"
        )
        for kind in KIND_ORDER:
            counts = summary["by_kind"].get(kind)
            if counts is None:
                continue
            print(
                f"  {KIND_LABELS[kind]:<11} {counts['total']:>3} total  "
                f"{counts['covered']:>3} referenced  {counts['missing']:>3} missing"
            )
        if missing:
            print("missing symbols:")
            for symbol in missing:
                location = f"baseline line {symbol.baseline_line}"
                print(f"  - {symbol.name} ({symbol.kind}, {location})")
        if docs_path is not None:
            print(f"coverage matrix: {display_path(docs_path, root)}")

    return EXIT_OK if not missing else EXIT_MISSING


if __name__ == "__main__":
    sys.exit(main())
