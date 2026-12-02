#!/usr/bin/env python3
"""Audit public performance and compatibility claims in quiescent docs.

Two independent checks are applied to every audited file:

1. Banned wording.  Phrases such as ``工业级吞吐``, ``商业级``, ``最快``,
   ``零缺陷`` and ``优于 MiniSat`` may only appear inside a negated clause
   (``不是`` / ``不宣称`` / ``不适合`` / ``not`` / ``never`` ...).  A positive
   occurrence is a violation because it asserts performance the project does
   not measure or support.

2. Calibration fields.  When a file presents public benchmark results
   (detected by ``PAR-2`` or an explicit "public instance results" marker),
   it must also carry the machine, MoonBit toolchain, conflict budget and
   PAR-2 caliber, and link to both public benchmark reports.  The two report
   files themselves are exempt from the self-link requirement.

Usage:
    python -I -B scripts/audit_claims.py
    python -I -B scripts/audit_claims.py --files README.md docs/GALLERY.md
    python -I -B scripts/audit_claims.py --json

Exit codes:
    0  every audited file passes
    1  at least one banned wording or missing calibration field
    2  operational error (missing or unreadable file)
"""

from __future__ import annotations

import argparse
import json
import re
import sys
from pathlib import Path

DEFAULT_FILES = (
    "README.md",
    "README.mbt.md",
    "docs/GALLERY.md",
    "docs/INTEGRATION.md",
    "ARCHITECTURE.md",
)

MOON_MOD = "moon.mod"
EXIT_OK = 0
EXIT_VIOLATION = 1
EXIT_ERROR = 2

# (pattern, human readable rule).  Patterns are applied case-insensitively.
BANNED_PATTERNS = (
    ("工业级吞吐", "asserts industrial-grade throughput"),
    ("商业级", "asserts commercial-grade quality"),
    ("最快", "asserts the fastest solver"),
    ("零缺陷", "asserts zero defects"),
    (r"优于\s*MiniSat", "asserts better-than-MiniSat results"),
    (r"industrial[- ]grade\s+throughput", "asserts industrial-grade throughput"),
    (r"commercial[- ]grade", "asserts commercial-grade quality"),
    (r"\bfastest\b", "asserts the fastest solver"),
    (r"zero[- ]defects?", "asserts zero defects"),
    (r"(?:better than|outperforms?)\s+MiniSat", "asserts better-than-MiniSat results"),
)

# Words that turn a banned phrase into a disclaimer.  The check looks at the
# clause immediately before the match, so a distant negation cannot mask a
# positive claim in a later sentence.
NEGATORS = (
    "不",
    "非",
    "未",
    "无",
    "没有",
    "并非",
    "不是",
    "不宣称",
    "不适合",
    "不声明",
    "不做",
    "不参与",
    "避免",
    "not ",
    "no ",
    "never",
    "cannot",
    "without",
    "isn't",
    "aren't",
    "doesn't",
    "don't",
)

RESULT_TRIGGERS = (
    "PAR-2",
    "公开实例结果",
    "公开基准结果",
    "公开实例数据",
    "public benchmark results",
)

REQUIRED_FIELDS = (
    ("machine", re.compile(r"机器|CPU|Windows|Linux|macOS")),
    ("toolchain", re.compile(r"工具链|MoonBit|moonc")),
    ("budget", re.compile(r"预算|budget", re.IGNORECASE)),
    ("PAR-2", re.compile(r"PAR-?2", re.IGNORECASE)),
)

REQUIRED_LINKS = (
    ("docs/PUBLIC-BENCHMARKS.md", re.compile(r"PUBLIC-BENCHMARKS\.md")),
    (
        "docs/PUBLIC-BENCHMARKS-INDUSTRIAL.md",
        re.compile(r"PUBLIC-BENCHMARKS-INDUSTRIAL\.md"),
    ),
)

SELF_REPORTS = {
    "PUBLIC-BENCHMARKS.md",
    "PUBLIC-BENCHMARKS-INDUSTRIAL.md",
}

CLAUSE_BREAK = re.compile(r"[。！？；\n]")
EVIDENCE_RE = re.compile(
    r"PUBLIC-BENCHMARKS|同机|实测|PAR-2|证据|benchmark",
    re.IGNORECASE,
)


class Violation:
    def __init__(self, path: Path, line: int, rule: str, detail: str, context: str) -> None:
        self.path = path
        self.line = line
        self.rule = rule
        self.detail = detail
        self.context = context

    def as_dict(self) -> dict:
        return {
            "file": str(self.path),
            "line": self.line,
            "rule": self.rule,
            "detail": self.detail,
            "context": self.context,
        }


def find_repo_root(start: Path) -> Path:
    for candidate in (start, *start.parents):
        if (candidate / MOON_MOD).is_file():
            return candidate
    return Path.cwd()


def line_number(text: str, offset: int) -> int:
    return text.count("\n", 0, offset) + 1


def clause_prefix(text: str, start: int, width: int = 80) -> str:
    prefix = text[max(0, start - width) : start]
    parts = CLAUSE_BREAK.split(prefix)
    return parts[-1] if parts else prefix


def is_negated(prefix: str) -> bool:
    lowered = prefix.lower()
    return any(negator in lowered for negator in NEGATORS)


def check_banned(path: Path, text: str) -> list[Violation]:
    violations: list[Violation] = []
    for pattern, detail in BANNED_PATTERNS:
        for match in re.finditer(pattern, text, re.IGNORECASE):
            prefix = clause_prefix(text, match.start())
            if is_negated(prefix):
                continue
            # "better than MiniSat" is acceptable only next to a pointer to the
            # measured comparison; the surrounding 200 characters must carry
            # an evidence marker.
            if "MiniSat" in match.group(0):
                window = text[max(0, match.start() - 200) : match.end() + 200]
                if EVIDENCE_RE.search(window):
                    continue
            violations.append(
                Violation(
                    path,
                    line_number(text, match.start()),
                    "banned-wording",
                    f'"{match.group(0)}" {detail}',
                    clause_prefix(text, match.start()).strip() + match.group(0),
                )
            )
    return violations


def check_calibration(path: Path, text: str) -> list[Violation]:
    if not any(trigger in text for trigger in RESULT_TRIGGERS):
        return []

    violations: list[Violation] = []
    first_line = 1
    for trigger in RESULT_TRIGGERS:
        offset = text.find(trigger)
        if offset >= 0:
            first_line = line_number(text, offset)
            break

    missing: list[str] = []
    for name, pattern in REQUIRED_FIELDS:
        if not pattern.search(text):
            missing.append(name)

    if path.name not in SELF_REPORTS:
        for target, pattern in REQUIRED_LINKS:
            if not pattern.search(text):
                missing.append(target)

    if missing:
        violations.append(
            Violation(
                path,
                first_line,
                "missing-calibration",
                "public benchmark results missing: " + ", ".join(missing),
                "",
            )
        )
    return violations


def audit(path: Path) -> list[Violation]:
    text = path.read_text(encoding="utf-8")
    return check_banned(path, text) + check_calibration(path, text)


def resolve(path_text: str, root: Path) -> Path:
    candidate = Path(path_text)
    if not candidate.is_absolute():
        candidate = Path.cwd() / candidate
    return candidate.resolve()


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description="Audit performance and compatibility claims in quiescent docs.",
    )
    parser.add_argument(
        "--files",
        nargs="+",
        default=None,
        help="files to audit (default: README.md README.mbt.md docs/GALLERY.md "
        "docs/INTEGRATION.md ARCHITECTURE.md)",
    )
    parser.add_argument("--json", action="store_true", help="print a JSON report")
    args = parser.parse_args(argv)

    root = find_repo_root(Path(__file__).resolve().parent)
    names = args.files if args.files else DEFAULT_FILES
    paths = [resolve(name, root) for name in names]

    for path in paths:
        if not path.is_file():
            print(f"error: audited file not found: {path}", file=sys.stderr)
            return EXIT_ERROR

    violations: list[Violation] = []
    try:
        for path in paths:
            violations.extend(audit(path))
    except OSError as error:
        print(f"error: cannot read input: {error}", file=sys.stderr)
        return EXIT_ERROR

    report = {
        "files": [str(path) for path in paths],
        "violations": [violation.as_dict() for violation in violations],
        "count": len(violations),
        "ok": not violations,
    }

    if args.json:
        print(json.dumps(report, ensure_ascii=False, indent=2))
    else:
        print(f"claims audit: {len(paths)} file(s), {len(violations)} violation(s)")
        for violation in violations:
            print(
                f"{violation.path}:{violation.line}: "
                f"[{violation.rule}] {violation.detail}"
            )

    return EXIT_OK if not violations else EXIT_VIOLATION


if __name__ == "__main__":
    raise SystemExit(main())
