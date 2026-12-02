#!/usr/bin/env python3
"""OPS-03: black-box CLI error and failure classification checks.

Runs the native release CLI and asserts both the process exit code and the
stderr category for usage, I/O, DIMACS and result-exit cases.  The script is
dependency-free and safe to run as ``python -I -B scripts/check_cli_errors.py``.

Categories recognised on stderr (first line):

* ``usage``           - ``quiescent: error: Failure: ...`` option/command error
* ``io``              - ``quiescent: error: Failure: cannot open input ...``
* ``unknown-command`` - ``quiescent: error: Failure: unknown command ...``
* ``parse``           - ``quiescent: error: line L, column C (byte offset B): ...``
* ``none``            - empty stderr; a normal SAT/UNSAT exit.

Exit status of this script: 0 all cases passed, 1 at least one case failed,
2 the CLI is missing or the invocation is invalid.
"""

from __future__ import annotations

import argparse
import json
import os
import re
import subprocess
import sys
import tempfile
import uuid

SCRIPT_DIR = os.path.dirname(os.path.abspath(__file__))
REPO_ROOT = os.path.dirname(SCRIPT_DIR)
DEFAULT_CLI = os.path.join(
    REPO_ROOT, "_build", "native", "release", "build", "cmd", "main", "main.exe"
)

ERROR_PREFIX = "quiescent: error: "
FAILURE_PREFIX = ERROR_PREFIX + "Failure: "
PARSE_LINE = re.compile(
    r"^quiescent: error: line \d+, column \d+ \(byte offset \d+\): .+"
)


def decode(data: bytes) -> str:
    """Decode captured bytes consistently on Windows and POSIX."""
    return data.decode("utf-8", errors="replace").replace("\r\n", "\n")


def classify_stderr(stderr: bytes) -> str:
    """Return the stderr category of a completed CLI run."""
    text = decode(stderr).strip()
    if not text:
        return "none"
    first = text.split("\n", 1)[0]
    if first.startswith(FAILURE_PREFIX):
        message = first[len(FAILURE_PREFIX) :]
        if message.startswith("cannot open input"):
            return "io"
        if message.startswith("unknown command"):
            return "unknown-command"
        return "usage"
    if PARSE_LINE.match(first):
        return "parse"
    return "other"


def missing_file() -> str:
    """A path that is guaranteed not to exist for the missing-file case."""
    name = "quiescent-ops03-missing-" + uuid.uuid4().hex + ".cnf"
    return os.path.join(tempfile.gettempdir(), name)


def build_cases() -> list[dict]:
    absent = missing_file()
    return [
        {
            "name": "negative-budget",
            "argv": ["solve", "--budget", "-1"],
            "stdin": "p cnf 0 0\n",
            "expected_exit": 2,
            "expected_category": "usage",
            "stderr_contains": [
                "Failure:",
                "invalid --budget value '-1': expected a non-negative integer",
            ],
            "stderr_forbidden": [],
            "stdout_contains": [],
            "note": "CLI option validation runs before the library, so this is a Failure.",
        },
        {
            "name": "negative-timeout",
            "argv": ["solve", "--timeout-ms", "-1"],
            "stdin": "p cnf 0 0\n",
            "expected_exit": 2,
            "expected_category": "usage",
            "stderr_contains": [
                "Failure:",
                "invalid --timeout-ms value '-1': expected a non-negative integer",
            ],
            "stderr_forbidden": [],
            "stdout_contains": [],
            "note": "CLI option validation runs before make_deadline.",
        },
        {
            "name": "illegal-option",
            "argv": ["solve", "--no-such-option"],
            "stdin": "p cnf 0 0\n",
            "expected_exit": 2,
            "expected_category": "usage",
            "stderr_contains": ["Failure:", "unknown solve option '--no-such-option'"],
            "stderr_forbidden": [],
            "stdout_contains": [],
            "note": "Unknown solve option is a usage error.",
        },
        {
            "name": "missing-file",
            "argv": ["solve", absent],
            "stdin": "",
            "expected_exit": 2,
            "expected_category": "io",
            "stderr_contains": ["Failure:", "cannot open input", os.path.basename(absent)],
            "stderr_forbidden": [],
            "stdout_contains": [],
            "note": "File open failure is a Failure (I/O), not a ParseError.",
        },
        {
            "name": "malformed-stdin",
            "argv": ["solve"],
            "stdin": "p cnf 1 1\n1\n",
            "expected_exit": 2,
            "expected_category": "parse",
            "stderr_contains": [
                "line 3, column 1 (byte offset 12): expected a token",
            ],
            "stderr_forbidden": ["Failure:"],
            "stdout_contains": [],
            "note": "Malformed DIMACS raises ParseError and reports line/column/offset.",
        },
        {
            "name": "learnt-true-input",
            "argv": ["solve"],
            "stdin": "p cnf 1 1\n1 0\n",
            "expected_exit": 10,
            "expected_category": "none",
            "stderr_contains": [],
            "stderr_forbidden": ["Failure:"],
            "stdout_contains": ["SAT", "v 1 0"],
            "note": (
                "DIMACS has no learnt bit: parse_dimacs always emits learnt=false. "
                "The CLI cannot express a learnt=true clause, so this probe records "
                "the actual behaviour, an ordinary SAT exit 10. The library-level "
                "rejection is covered by src/error_test.mbt."
            ),
        },
        {
            "name": "unknown-command",
            "argv": ["frobnicate"],
            "stdin": "",
            "expected_exit": 2,
            "expected_category": "unknown-command",
            "stderr_contains": ["Failure:", "unknown command 'frobnicate'"],
            "stderr_forbidden": [],
            "stdout_contains": [],
            "note": "Unknown top-level command is a usage error.",
        },
        {
            "name": "empty-formula",
            "argv": ["solve"],
            "stdin": "p cnf 0 0\n",
            "expected_exit": 10,
            "expected_category": "none",
            "stderr_contains": [],
            "stderr_forbidden": ["Failure:"],
            "stdout_contains": ["SAT", "v 0"],
            "note": "Empty formula is SAT (exit 10) and must not be recorded as an error.",
        },
    ]


def resolve_cli(value: str | None) -> str:
    if value:
        return os.path.abspath(value)
    candidates = [DEFAULT_CLI]
    if DEFAULT_CLI.endswith(".exe"):
        candidates.append(DEFAULT_CLI[:-4])
    for candidate in candidates:
        if os.path.isfile(candidate):
            return candidate
    return DEFAULT_CLI


def run_case(cli: str, case: dict, timeout: float) -> dict:
    record = {
        "name": case["name"],
        "argv": case["argv"],
        "stdin": case["stdin"],
        "expected_exit": case["expected_exit"],
        "expected_category": case["expected_category"],
        "note": case["note"],
        "actual_exit": None,
        "actual_category": None,
        "stderr_head": "",
        "stdout_head": "",
        "ok": False,
        "reasons": [],
    }
    try:
        proc = subprocess.run(
            [cli, *case["argv"]],
            input=case["stdin"].encode("utf-8"),
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            cwd=REPO_ROOT,
            timeout=timeout,
        )
    except subprocess.TimeoutExpired:
        record["actual_exit"] = "timeout"
        record["actual_category"] = "timeout"
        record["reasons"].append(f"process exceeded {timeout:g}s")
        return record
    except OSError as error:
        record["actual_exit"] = "os-error"
        record["actual_category"] = "os-error"
        record["reasons"].append(f"cannot execute CLI: {error}")
        return record

    stderr_text = decode(proc.stderr)
    stdout_text = decode(proc.stdout)
    record["actual_exit"] = proc.returncode
    record["actual_category"] = classify_stderr(proc.stderr)
    record["stderr_head"] = stderr_text.strip().split("\n", 1)[0] if stderr_text.strip() else ""
    record["stdout_head"] = stdout_text.strip().split("\n", 1)[0] if stdout_text.strip() else ""

    if proc.returncode != case["expected_exit"]:
        record["reasons"].append(
            f"exit {proc.returncode} != expected {case['expected_exit']}"
        )
    if record["actual_category"] != case["expected_category"]:
        record["reasons"].append(
            "stderr category "
            f"{record['actual_category']!r} != expected {case['expected_category']!r}"
        )
    for needle in case["stderr_contains"]:
        if needle not in stderr_text:
            record["reasons"].append(f"stderr missing {needle!r}")
    for needle in case["stderr_forbidden"]:
        if needle in stderr_text:
            record["reasons"].append(f"stderr unexpectedly contains {needle!r}")
    for needle in case["stdout_contains"]:
        if needle not in stdout_text:
            record["reasons"].append(f"stdout missing {needle!r}")
    record["ok"] = not record["reasons"]
    return record


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(
        description="Black-box CLI error classification checks for quiescent."
    )
    parser.add_argument(
        "--cli",
        default=None,
        help=(
            "path to the native CLI (default: "
            "_build/native/release/build/cmd/main/main.exe)"
        ),
    )
    parser.add_argument(
        "--json",
        action="store_true",
        help="emit a machine-readable JSON report instead of a text table",
    )
    parser.add_argument(
        "--timeout",
        type=float,
        default=60.0,
        help="per-case subprocess timeout in seconds (default: 60)",
    )
    args = parser.parse_args(argv)
    if args.timeout <= 0:
        parser.error("--timeout must be positive")

    if hasattr(sys.stdout, "reconfigure"):
        sys.stdout.reconfigure(encoding="utf-8", errors="replace")
    if hasattr(sys.stderr, "reconfigure"):
        sys.stderr.reconfigure(encoding="utf-8", errors="replace")

    cli = resolve_cli(args.cli)
    if not os.path.isfile(cli):
        print(f"error: CLI not found: {cli}", file=sys.stderr)
        print(
            "build it first with: moon build --target native --release",
            file=sys.stderr,
        )
        return 2

    cases = build_cases()
    records = [run_case(cli, case, args.timeout) for case in cases]
    passed = sum(1 for record in records if record["ok"])
    total = len(records)
    all_ok = passed == total

    if args.json:
        report = {
            "cli": cli,
            "timeout_seconds": args.timeout,
            "ok": all_ok,
            "passed": passed,
            "total": total,
            "cases": records,
        }
        print(json.dumps(report, ensure_ascii=True, indent=2))
    else:
        for record in records:
            status = "PASS" if record["ok"] else "FAIL"
            print(
                f"[{status}] {record['name']}: "
                f"exit={record['actual_exit']} "
                f"category={record['actual_category']}"
            )
            print(f"       argv: {' '.join(record['argv'])}")
            if record["stderr_head"]:
                print(f"       stderr: {record['stderr_head']!r}")
            if record["stdout_head"]:
                print(f"       stdout: {record['stdout_head']!r}")
            for reason in record["reasons"]:
                print(f"       reason: {reason}")
        print(f"{passed}/{total} CLI error cases passed")

    return 0 if all_ok else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
