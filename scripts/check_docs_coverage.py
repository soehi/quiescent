#!/usr/bin/env python3
"""Check that docs/API.md gives every baseline symbol its own section.

The public surface is frozen in `docs/api-baseline.txt`.  This script parses
that baseline, extracts every public symbol (top-level functions, types,
methods, and the public suberror), and requires `docs/API.md` to contain an
independent third-level heading for each one:

    ### `symbol`

A symbol mentioned only in prose or in a table does not count.  The heading
must be followed by a non-empty section body.  The baseline declaration text
is also required to appear verbatim in that section, so a hand-edited signature
fails the check.

Usage:
    python -I -B scripts/check_docs_coverage.py
    python -I -B scripts/check_docs_coverage.py \
        --baseline docs/api-baseline.txt --docs docs/API.md
    python -I -B scripts/check_docs_coverage.py --json

Exit codes:
    0  every baseline symbol has exactly one non-empty section
    1  missing symbol, duplicate heading, empty section, or signature mismatch
    2  operational error (missing file, unreadable input)
"""

from __future__ import annotations

import argparse
import json
import re
import sys
from pathlib import Path

DEFAULT_BASELINE = Path("docs") / "api-baseline.txt"
DEFAULT_DOCS = Path("docs") / "API.md"
MOON_MOD = "moon.mod"

EXIT_OK = 0
EXIT_COVERAGE = 1
EXIT_ERROR = 2

FUNCTION_RE = re.compile(
    r"^pub\s+fn\s+([A-Za-z_][A-Za-z0-9_]*(?:::[A-Za-z_][A-Za-z0-9_]*)?)\s*\(",
    re.MULTILINE,
)
TYPE_RE = re.compile(
    r"^pub\s+(struct|enum|suberror)\s+([A-Za-z_][A-Za-z0-9_]*)",
    re.MULTILINE,
)
DOC_HEADING_RE = re.compile(r"^###\s+`([^`\n]+)`\s*$", re.MULTILINE)
ANY_HEADING_RE = re.compile(r"^#{1,6}\s+.*$", re.MULTILINE)


class Symbol:
    def __init__(self, name: str, kind: str, declaration: str, line: int) -> None:
        self.name = name
        self.kind = kind
        self.declaration = declaration
        self.line = line

    def as_dict(self) -> dict:
        return {
            "name": self.name,
            "kind": self.kind,
            "baseline_line": self.line,
        }


def find_repo_root(start: Path) -> Path:
    for candidate in (start, *start.parents):
        if (candidate / MOON_MOD).is_file():
            return candidate
    return Path.cwd()


def read_text(path: Path) -> str:
    return path.read_text(encoding="utf-8")


def extract_declaration(lines: list[str], start: int) -> str:
    """Return a function line or a complete type block starting at `start`."""
    first = lines[start].rstrip()
    if not first.startswith("pub fn "):
        block = [first]
        index = start + 1
        while index < len(lines):
            text = lines[index].rstrip()
            block.append(text)
            index += 1
            if text == "}":
                break
        return "\n".join(block)
    return first


def parse_baseline(text: str) -> list[Symbol]:
    lines = text.replace("\r\n", "\n").replace("\r", "\n").split("\n")
    symbols: list[Symbol] = []
    seen: set[str] = set()

    for index, line in enumerate(lines):
        match = FUNCTION_RE.match(line)
        if match:
            name = match.group(1)
            if name not in seen:
                seen.add(name)
                symbols.append(
                    Symbol(name, "function", extract_declaration(lines, index), index + 1)
                )
            continue
        match = TYPE_RE.match(line)
        if match:
            kind, name = match.group(1), match.group(2)
            if name not in seen:
                seen.add(name)
                symbols.append(
                    Symbol(name, kind, extract_declaration(lines, index), index + 1)
                )

    return symbols


def parse_doc_sections(text: str) -> list[tuple[str, str]]:
    """Return (heading name, section body) for every `### `name`` heading."""
    normalized = text.replace("\r\n", "\n").replace("\r", "\n")
    headings = list(ANY_HEADING_RE.finditer(normalized))
    sections: list[tuple[str, str]] = []
    for position, match in enumerate(headings):
        heading_match = DOC_HEADING_RE.match(match.group(0))
        if heading_match is None:
            continue
        body_start = match.end()
        body_end = headings[position + 1].start() if position + 1 < len(headings) else len(normalized)
        sections.append((heading_match.group(1).strip(), normalized[body_start:body_end].strip()))
    return sections


def normalize_block(text: str) -> str:
    return "\n".join(line.rstrip() for line in text.replace("\r\n", "\n").split("\n")).strip()


def check(baseline_path: Path, docs_path: Path) -> dict:
    symbols = parse_baseline(read_text(baseline_path))
    sections = parse_doc_sections(read_text(docs_path))

    by_name: dict[str, list[tuple[str, str]]] = {}
    for name, body in sections:
        by_name.setdefault(name, []).append((name, body))

    missing: list[dict] = []
    duplicates: list[dict] = []
    empty: list[dict] = []
    mismatched: list[dict] = []
    covered = 0

    for symbol in symbols:
        entries = by_name.get(symbol.name, [])
        if not entries:
            missing.append(symbol.as_dict())
            continue
        if len(entries) > 1:
            duplicates.append({"name": symbol.name, "count": len(entries)})
        body = entries[0][1]
        if not body:
            empty.append({"name": symbol.name})
            continue
        if normalize_block(symbol.declaration) not in normalize_block(body):
            mismatched.append(symbol.as_dict())
            continue
        covered += 1

    return {
        "baseline": str(baseline_path),
        "docs": str(docs_path),
        "total": len(symbols),
        "covered": covered,
        "missing": missing,
        "duplicate_headings": duplicates,
        "empty_sections": empty,
        "signature_mismatches": mismatched,
        "ok": not missing and not duplicates and not empty and not mismatched,
    }


def resolve(path: str | None, root: Path, default: Path) -> Path:
    if path is None:
        return root / default
    candidate = Path(path)
    if not candidate.is_absolute():
        candidate = Path.cwd() / candidate
    return candidate.resolve()


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description="Check that docs/API.md covers every symbol in docs/api-baseline.txt.",
    )
    parser.add_argument("--baseline", default=None, help="API baseline path (default: docs/api-baseline.txt)")
    parser.add_argument("--docs", default=None, help="API reference path (default: docs/API.md)")
    parser.add_argument("--json", action="store_true", help="print a JSON summary instead of text")
    args = parser.parse_args(argv)

    root = find_repo_root(Path(__file__).resolve().parent)
    baseline_path = resolve(args.baseline, root, DEFAULT_BASELINE)
    docs_path = resolve(args.docs, root, DEFAULT_DOCS)

    for label, path in (("baseline", baseline_path), ("docs", docs_path)):
        if not path.is_file():
            print(f"error: {label} file not found: {path}", file=sys.stderr)
            return EXIT_ERROR

    try:
        result = check(baseline_path, docs_path)
    except OSError as error:
        print(f"error: cannot read input: {error}", file=sys.stderr)
        return EXIT_ERROR

    if args.json:
        print(json.dumps(result, ensure_ascii=False, indent=2))
    else:
        print(
            f"API coverage: {result['covered']}/{result['total']} symbols covered "
            f"({len(result['missing'])} missing)"
        )
        print(
            "sections: "
            f"{len(result['duplicate_headings'])} duplicate, "
            f"{len(result['empty_sections'])} empty, "
            f"{len(result['signature_mismatches'])} signature mismatch"
        )
        for item in result["missing"]:
            print(f"  missing: {item['name']} (baseline line {item['baseline_line']})")
        for item in result["duplicate_headings"]:
            print(f"  duplicate heading: {item['name']} x{item['count']}")
        for item in result["empty_sections"]:
            print(f"  empty section: {item['name']}")
        for item in result["signature_mismatches"]:
            print(f"  signature mismatch: {item['name']} (baseline line {item['baseline_line']})")

    return EXIT_OK if result["ok"] else EXIT_COVERAGE


if __name__ == "__main__":
    raise SystemExit(main())
