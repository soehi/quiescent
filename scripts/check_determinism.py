#!/usr/bin/env python3
"""Check Quiescent's deterministic-output contract.

For every ``--instance`` the native release CLI is run ``--runs`` times
(default 3).  Exit code, ``result``, ``model`` and every ``stats`` field are
compared; wall-clock, elapsed, deadline and RSS/memory fields are excluded.
A single differing field makes the script exit 1.

When ``--target`` is given (repeatable, ``native|wasm-gc|js``) the matching
``moon test`` command is executed and its exit code recorded.  Any failing or
unverifiable target also makes the script exit 1.

Usage:
    moon build --target native --release
    python -I -B scripts/check_determinism.py \
        --runs 3 \
        --instance examples/formula_sat.cnf \
        --instance examples/bench/php_7_6.cnf

Options:
    --budget N      Forwarded to ``solve --budget N`` (conflict budget).
    --timeout SEC   Per-invocation subprocess timeout in seconds (not a solver
                    deadline; a wall-clock deadline would make results depend
                    on machine speed and is intentionally not forwarded).
    --cli PATH      CLI to test.  Defaults to the native release build under
                    _build/native/release/build/cmd/main/{main.exe,main}.
                    A ``.py`` path is launched with the current interpreter,
                    which keeps negative tests self-contained.
    --json          Print one JSON summary object instead of human text.
"""

from __future__ import annotations

import argparse
import json
import shutil
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DEFAULT_CLI_DIR = ROOT / "_build" / "native" / "release" / "build" / "cmd" / "main"

# Fields whose values depend on the machine, the OS scheduler or the wall
# clock.  They are stripped before comparison and reported in the output.
MEMORY_KEYS = frozenset(
    {
        "peak_rss_kb",
        "rss_kb",
        "max_rss_kb",
        "peak_memory_kb",
        "memory_kb",
        "memory",
        "vm_hwm_kb",
    }
)
WALL_KEYS = frozenset(
    {
        "wall_time_ms",
        "wall_time_s",
        "wall_time_us",
        "wall_time_ns",
        "wall_ms",
        "wall_us",
        "wall_ns",
        "elapsed_ms",
        "elapsed_s",
        "elapsed_us",
        "elapsed_ns",
        "time_ms",
        "time_s",
        "time_us",
        "time_ns",
        "duration_ms",
        "duration_s",
        "duration_us",
        "duration_ns",
    }
)
DEADLINE_KEYS = frozenset(
    {
        "deadline",
        "deadline_ms",
        "deadline_us",
        "deadline_ns",
    }
)
EXCLUDED_KEYS = MEMORY_KEYS | WALL_KEYS | DEADLINE_KEYS

TARGET_COMMANDS = {
    "native": ("moon", "test", "--target", "native"),
    "wasm-gc": ("moon", "test", "--target", "wasm-gc", "--release"),
    "js": ("moon", "test", "--target", "js"),
}
EXIT_RESULTS = {10: "sat", 20: "unsat", 1: "unknown"}


class SetupError(RuntimeError):
    """Bad arguments, missing CLI or missing instance file (exit 2)."""


def exclusion_reason(key: str) -> str:
    if key in MEMORY_KEYS:
        return "memory/RSS"
    if key in DEADLINE_KEYS:
        return "deadline"
    return "wall clock"


def resolve_cli(override: Path | None) -> Path:
    if override is not None:
        candidate = override.expanduser()
        if candidate.is_dir():
            for name in ("main.exe", "main"):
                nested = candidate / name
                if nested.is_file():
                    return nested.resolve()
            raise SetupError(f"no main.exe/main under CLI directory: {candidate}")
        if not candidate.is_file():
            raise SetupError(f"CLI not found: {candidate}")
        return candidate.resolve()
    for name in ("main.exe", "main"):
        candidate = DEFAULT_CLI_DIR / name
        if candidate.is_file():
            return candidate.resolve()
    raise SetupError(
        f"native release CLI not found under {DEFAULT_CLI_DIR}; "
        "run: moon build --target native --release"
    )


def cli_argv(cli: Path, args: list[str]) -> list[str]:
    # Supporting a Python wrapper keeps the negative test in a temp directory
    # instead of touching repository sources.
    if cli.suffix.lower() == ".py":
        return [sys.executable, str(cli), *args]
    return [str(cli), *args]


def resolve_instance(raw: str) -> Path:
    path = Path(raw).expanduser()
    if not path.is_absolute():
        path = Path.cwd() / path
    path = path.resolve()
    if not path.is_file():
        raise SetupError(f"instance not found: {path}")
    return path


def parse_json_stdout(text: str) -> tuple[dict | None, str | None]:
    stripped = text.strip()
    if not stripped:
        return None, "stdout is empty"
    try:
        document = json.loads(stripped)
    except json.JSONDecodeError:
        document = None
        for line in reversed(stripped.splitlines()):
            line = line.strip()
            if not line:
                continue
            try:
                document = json.loads(line)
                break
            except json.JSONDecodeError:
                continue
        if document is None:
            return None, "stdout is not a JSON object"
    if not isinstance(document, dict):
        return None, "JSON payload is not an object"
    return document, None


def normalize(payload: dict) -> tuple[dict, list[tuple[str, str]]]:
    """Drop environment-dependent fields and report what was dropped."""
    excluded: list[tuple[str, str]] = []

    def walk(value: object, prefix: str) -> object:
        if isinstance(value, dict):
            cleaned: dict[str, object] = {}
            for key, child in value.items():
                path = f"{prefix}.{key}" if prefix else key
                if key in EXCLUDED_KEYS:
                    excluded.append((path, exclusion_reason(key)))
                    continue
                cleaned[key] = walk(child, path)
            return cleaned
        return value

    cleaned = walk(payload, "")
    assert isinstance(cleaned, dict)
    return cleaned, excluded


def diff_values(a: object, b: object, path: str = "") -> list[tuple[str, object, object]]:
    if type(a) is not type(b):
        return [(path or "<root>", a, b)]
    if isinstance(a, dict):
        differences: list[tuple[str, object, object]] = []
        for key in sorted(set(a) | set(b)):
            child_path = f"{path}.{key}" if path else key
            if key not in a:
                differences.append((child_path, "<absent>", b[key]))
            elif key not in b:
                differences.append((child_path, a[key], "<absent>"))
            else:
                differences.extend(diff_values(a[key], b[key], child_path))
        return differences
    if isinstance(a, list):
        if a != b:
            return [(path or "<root>", a, b)]
        return []
    if a != b:
        return [(path or "<root>", a, b)]
    return []


def short(value: object, limit: int = 120) -> str:
    text = json.dumps(value, ensure_ascii=False, separators=(",", ":"))
    if len(text) > limit:
        return text[: limit - 3] + "..."
    return text


class RunRecord:
    def __init__(
        self,
        exit_code: int | None,
        payload: dict | None,
        error: str | None,
        stderr: str,
    ) -> None:
        self.exit_code = exit_code
        self.payload = payload
        self.error = error
        self.stderr = stderr


def run_cli_once(
    cli: Path,
    instance: Path,
    budget: int | None,
    timeout: float | None,
) -> RunRecord:
    args = ["solve", "--json"]
    if budget is not None:
        args.extend(["--budget", str(budget)])
    args.append(str(instance))
    try:
        process = subprocess.run(
            cli_argv(cli, args),
            cwd=ROOT,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            timeout=timeout,
            check=False,
        )
    except subprocess.TimeoutExpired:
        return RunRecord(None, None, f"timed out after {timeout}s", "")
    except OSError as error:
        return RunRecord(None, None, f"cannot execute CLI: {error}", "")

    stdout = process.stdout.decode("utf-8", "replace")
    stderr = process.stderr.decode("utf-8", "replace")
    payload, parse_error = parse_json_stdout(stdout)
    return RunRecord(process.returncode, payload, parse_error, stderr)


def compare_runs(records: list[RunRecord]) -> list[str]:
    base = records[0]
    problems: list[str] = []

    base_clean: dict | None = None
    if base.payload is None:
        detail = f": {base.error}" if base.error else ""
        problems.append(f"run 1 produced no JSON{detail}")
    else:
        base_clean, _ = normalize(base.payload)
    if base.exit_code is None:
        problems.append(f"run 1 did not exit normally: {base.error}")

    for index, record in enumerate(records[1:], start=2):
        if record.exit_code != base.exit_code:
            problems.append(
                f"run 1 vs run {index}: exit code {base.exit_code} != {record.exit_code}"
            )
        if record.payload is None:
            detail = f": {record.error}" if record.error else ""
            problems.append(f"run {index} produced no JSON{detail}"
                            f" (stderr: {short(record.stderr.strip(), 200)})")
            continue
        if base_clean is not None:
            clean, _ = normalize(record.payload)
            for path, left, right in diff_values(base_clean, clean):
                problems.append(
                    f"run 1 vs run {index}: {path} {short(left)} != {short(right)}"
                )
    return problems


def describe_compared(payload: dict) -> tuple[list[str], list[str]]:
    top_level = [key for key in payload if key != "stats"]
    stats = sorted(payload.get("stats", {})) if isinstance(payload.get("stats"), dict) else []
    compared = [f"{key} (as emitted)" for key in top_level]
    compared.extend(f"stats.{key}" for key in stats)
    return compared, stats


def run_target(target: str, timeout: float | None) -> dict:
    command = list(TARGET_COMMANDS[target])
    if target == "js" and shutil.which("node") is None:
        return {
            "target": target,
            "command": " ".join(command),
            "exit_code": None,
            "ok": False,
            "status": "environment-missing",
            "tail": ["node not found on PATH; js target not verified"],
        }
    if shutil.which(command[0]) is None:
        return {
            "target": target,
            "command": " ".join(command),
            "exit_code": None,
            "ok": False,
            "status": "environment-missing",
            "tail": [f"{command[0]} not found on PATH"],
        }
    try:
        process = subprocess.run(
            command,
            cwd=ROOT,
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            timeout=timeout,
            check=False,
        )
    except subprocess.TimeoutExpired:
        return {
            "target": target,
            "command": " ".join(command),
            "exit_code": None,
            "ok": False,
            "status": "timeout",
            "tail": [f"timed out after {timeout}s"],
        }
    except OSError as error:
        return {
            "target": target,
            "command": " ".join(command),
            "exit_code": None,
            "ok": False,
            "status": "error",
            "tail": [f"cannot execute: {error}"],
        }

    output = process.stdout.decode("utf-8", "replace")
    lines = [line.rstrip() for line in output.splitlines() if line.strip()]
    return {
        "target": target,
        "command": " ".join(command),
        "exit_code": process.returncode,
        "ok": process.returncode == 0,
        "status": "passed" if process.returncode == 0 else "failed",
        "tail": lines[-8:],
    }


def configure_stdio() -> None:
    for stream in (sys.stdout, sys.stderr):
        reconfigure = getattr(stream, "reconfigure", None)
        if reconfigure is not None:
            try:
                reconfigure(encoding="utf-8")
            except (OSError, ValueError):
                pass


def main() -> int:
    configure_stdio()
    parser = argparse.ArgumentParser(
        description="Check Quiescent output determinism across repeated runs.",
    )
    parser.add_argument(
        "--instance",
        action="append",
        required=True,
        metavar="CNF",
        help="DIMACS instance to solve; repeat for multiple instances",
    )
    parser.add_argument(
        "--runs",
        type=int,
        default=3,
        metavar="N",
        help="runs per instance (default: 3)",
    )
    parser.add_argument(
        "--budget",
        type=int,
        default=None,
        metavar="N",
        help="conflict budget forwarded as solve --budget N",
    )
    parser.add_argument(
        "--timeout",
        type=float,
        default=None,
        metavar="SEC",
        help="per-invocation subprocess timeout in seconds (not a solver deadline)",
    )
    parser.add_argument("--cli", type=Path, default=None, help="CLI executable override")
    parser.add_argument(
        "--target",
        action="append",
        choices=sorted(TARGET_COMMANDS),
        default=None,
        metavar="TARGET",
        help="also run moon test for native|wasm-gc|js; repeatable",
    )
    parser.add_argument(
        "--json",
        action="store_true",
        help="print one JSON summary object instead of human-readable text",
    )
    args = parser.parse_args()

    if args.runs < 1:
        parser.error("--runs must be at least 1")
    if args.budget is not None and args.budget < 0:
        parser.error("--budget must be non-negative")
    if args.timeout is not None and args.timeout <= 0:
        parser.error("--timeout must be positive")

    try:
        cli = resolve_cli(args.cli)
        instances = [resolve_instance(raw) for raw in args.instance]
    except SetupError as error:
        print(f"error: {error}", file=sys.stderr)
        return 2

    report: dict = {
        "ok": True,
        "cli": str(cli),
        "runs": args.runs,
        "budget": args.budget,
        "instances": [],
        "targets": [],
        "excluded_policy": sorted(EXCLUDED_KEYS),
    }

    human_lines: list[str] = []
    human_lines.append(f"CLI: {cli}")
    human_lines.append(
        f"runs: {args.runs}  budget: {args.budget if args.budget is not None else 'default'}"
    )
    human_lines.append(
        "excluded policy: wall-clock / elapsed / duration / deadline / RSS / memory fields"
    )

    for instance in instances:
        records = [
            run_cli_once(cli, instance, args.budget, args.timeout)
            for _ in range(args.runs)
        ]
        problems = compare_runs(records)

        normalized_payload, excluded = ([], [])
        if records[0].payload is not None:
            normalized_payload, excluded = normalize(records[0].payload)
        else:
            normalized_payload, excluded = {}, []

        compared, stats_keys = describe_compared(normalized_payload)
        excluded_text = ", ".join(
            f"{path} [{reason}]" for path, reason in excluded
        ) or "none (current payload has no wall-clock/RSS/deadline fields)"
        stats_memory = [
            path
            for path, reason in excluded
            if reason == "memory/RSS" and path.startswith("stats.")
        ]

        consistent = not problems
        report["ok"] = report["ok"] and consistent
        report["instances"].append(
            {
                "instance": str(instance),
                "runs": args.runs,
                "compared": args.runs > 1,
                "consistent": consistent,
                "exit_code": records[0].exit_code,
                "result": normalized_payload.get("result"),
                "model_length": len(normalized_payload.get("model", []))
                if isinstance(normalized_payload.get("model"), list)
                else None,
                "compared_fields": compared,
                "excluded_fields": excluded_text,
                "stats_memory_fields_excluded": stats_memory,
                "mismatches": problems,
            }
        )

        if consistent and args.runs > 1:
            human_lines.append(
                f"[OK] {instance}: {args.runs}/{args.runs} 一致 "
                f"({args.runs}/{args.runs} consistent, "
                f"exit={records[0].exit_code}, "
                f"result={normalized_payload.get('result')})"
            )
        elif consistent:
            human_lines.append(
                f"[SKIP] {instance}: single run, no comparison "
                f"(exit={records[0].exit_code}, "
                f"result={normalized_payload.get('result')})"
            )
        else:
            human_lines.append(
                f"[FAIL] {instance}: {args.runs - 1}/{args.runs} 对比存在不一致"
            )
            for problem in problems:
                human_lines.append(f"       - {problem}")
        human_lines.append(f"       compared: {', '.join(compared) or 'exit code only'}")
        human_lines.append(f"       excluded: {excluded_text}")
        if stats_memory:
            human_lines.append(
                "       note: stats memory fields were explicitly removed "
                "before comparison"
            )

    targets = args.target or []
    for target in targets:
        outcome = run_target(target, args.timeout)
        report["targets"].append(outcome)
        report["ok"] = report["ok"] and outcome["ok"]
        status = "OK" if outcome["ok"] else "FAIL"
        exit_text = outcome["exit_code"] if outcome["exit_code"] is not None else outcome["status"]
        human_lines.append(
            f"[{status}] target {outcome['target']}: {outcome['command']} "
            f"(exit={exit_text})"
        )
        for line in outcome["tail"]:
            human_lines.append(f"       | {line}")

    if args.json:
        print(json.dumps(report, ensure_ascii=False, indent=2))
    else:
        print("\n".join(human_lines))
        if report["ok"]:
            print("RESULT: deterministic")
        else:
            print("RESULT: NOT deterministic")
    return 0 if report["ok"] else 1


if __name__ == "__main__":
    sys.exit(main())
