#!/usr/bin/env python3
"""Generate UNSAT certificates with the native CLI and verify them independently.

The CLI must exit 20 (UNSAT) before a certificate is accepted.  Exit 10 (SAT)
does not need a certificate, and exit 0/1 (UNKNOWN or timeout) is never treated
as a valid certificate.  Checker failures make this script exit 1.

Exit codes:
  0  every requested instance matched its expected result and certificate checks passed
  1  a certificate was rejected, an instance returned the wrong result, or UNKNOWN/timeout
  2  usage error, missing native CLI, or missing external checker executable
"""

from __future__ import annotations

import argparse
import importlib.util
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
from dataclasses import dataclass
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent
CHECK_DRUP = REPO_ROOT / "scripts" / "check_drup.py"
CLI_CANDIDATES = (
    REPO_ROOT / "_build" / "native" / "release" / "build" / "cmd" / "main" / "main.exe",
    REPO_ROOT / "_build" / "native" / "release" / "build" / "cmd" / "main" / "main",
)
CHECKERS = ("internal", "dratify", "drat-trim")
CHECKER_TIMEOUT = 600.0
SOLVER_EXIT_UNKNOWN = 1
SOLVER_EXIT_SAT = 10
SOLVER_EXIT_UNSAT = 20
EXIT_OK = 0
EXIT_FAIL = 1
EXIT_USAGE = 2


class UsageError(Exception):
    """Bad invocation or unreadable input; reported with exit code 2."""


class CheckerUnavailable(UsageError):
    """An external checker executable is not installed."""


@dataclass
class Job:
    path: Path
    expected: str = "unsat"
    name: str | None = None
    unit_clause: bool = False
    certificate: Path | None = None
    budget: int | None = None
    timeout: float | None = None

    @property
    def label(self) -> str:
        return self.name or self.path.name


@dataclass
class Outcome:
    job: Job
    status: str
    detail: str
    solver_exit: int | None = None
    proof: Path | None = None
    checker: str | None = None


def safe_stem(text: str) -> str:
    cleaned = re.sub(r"[^A-Za-z0-9_.-]+", "_", text).strip("._")
    return cleaned or "instance"


def resolve_cli(explicit: str | None) -> Path:
    if explicit:
        path = Path(explicit).expanduser()
        if not path.is_file():
            raise UsageError(f"--cli path does not exist: {path}")
        return path.resolve()
    for candidate in CLI_CANDIDATES:
        if candidate.is_file():
            return candidate
    rendered = ", ".join(str(path) for path in CLI_CANDIDATES)
    raise UsageError(
        "native release CLI not found; run 'moon build --target native --release' "
        f"or pass --cli PATH (looked for: {rendered})"
    )


def load_internal_checker():
    if not CHECK_DRUP.is_file():
        raise UsageError(f"internal checker is missing: {CHECK_DRUP}")
    spec = importlib.util.spec_from_file_location("quiescent_check_drup", CHECK_DRUP)
    if spec is None or spec.loader is None:
        raise UsageError(f"cannot load internal checker: {CHECK_DRUP}")
    module = importlib.util.module_from_spec(spec)
    try:
        spec.loader.exec_module(module)
    except Exception as error:  # pragma: no cover - defensive import guard
        raise UsageError(f"cannot load internal checker {CHECK_DRUP}: {error}") from error
    if not hasattr(module, "check"):
        raise UsageError(f"internal checker has no check() function: {CHECK_DRUP}")
    return module.check


def resolve_external_checker(name: str) -> Path:
    found = shutil.which(name)
    if not found:
        hint = {
            "dratify": (
                "the PyPI 'dratify' package has no console entry point; provide a "
                "'dratify' executable wrapper on PATH that accepts CNF PROOF and exits 0"
            ),
            "drat-trim": (
                "build https://github.com/marijnheule/drat-trim and put the resulting "
                "drat-trim executable on PATH"
            ),
        }[name]
        raise CheckerUnavailable(f"checker '{name}' executable not found on PATH; {hint}")
    return Path(found).resolve()


def parse_job(entry: object, matrix: Path) -> Job:
    if isinstance(entry, str):
        return Job(path=Path(entry).expanduser())
    if not isinstance(entry, dict):
        raise UsageError(f"{matrix}: each matrix entry must be a string or object")
    allowed = {"path", "expected", "name", "unit_clause", "certificate", "budget", "timeout"}
    unknown = sorted(set(entry) - allowed)
    if unknown:
        raise UsageError(f"{matrix}: unknown matrix keys: {', '.join(unknown)}")
    path = entry.get("path")
    if not isinstance(path, str) or not path:
        raise UsageError(f"{matrix}: entry is missing a string 'path'")
    expected = str(entry.get("expected", "unsat")).lower()
    if expected not in {"unsat", "sat", "any"}:
        raise UsageError(f"{matrix}: expected must be unsat, sat, or any")
    name = entry.get("name")
    if name is not None and not isinstance(name, str):
        raise UsageError(f"{matrix}: 'name' must be a string")
    unit_clause = bool(entry.get("unit_clause", False))
    certificate = entry.get("certificate")
    if certificate is not None and not isinstance(certificate, str):
        raise UsageError(f"{matrix}: 'certificate' must be a path string")
    budget = entry.get("budget")
    if budget is not None and (not isinstance(budget, int) or isinstance(budget, bool) or budget < 0):
        raise UsageError(f"{matrix}: 'budget' must be a non-negative integer")
    timeout = entry.get("timeout")
    if timeout is not None:
        if isinstance(timeout, bool) or not isinstance(timeout, (int, float)) or timeout < 0:
            raise UsageError(f"{matrix}: 'timeout' must be a non-negative number of seconds")
        timeout = float(timeout)
    return Job(
        path=Path(path).expanduser(),
        expected=expected,
        name=name,
        unit_clause=unit_clause,
        certificate=Path(certificate).expanduser() if certificate else None,
        budget=budget,
        timeout=timeout,
    )


def load_matrix(path: Path) -> list[Job]:
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError) as error:
        raise UsageError(f"cannot read matrix {path}: {error}") from error
    if isinstance(data, dict):
        entries = data.get("instances")
    else:
        entries = data
    if not isinstance(entries, list):
        raise UsageError(f"{path}: expected a JSON list or an object with an 'instances' list")
    return [parse_job(entry, path) for entry in entries]


def make_unit_variant(source: Path, destination: Path) -> Path:
    try:
        text = source.read_text(encoding="utf-8-sig")
    except OSError as error:
        raise UsageError(f"cannot read CNF {source}: {error}") from error
    lines = text.splitlines()
    header_index = None
    variables = clauses = None
    for index, line in enumerate(lines):
        fields = line.split()
        if not fields or fields[0] == "c":
            continue
        if fields[:2] != ["p", "cnf"] or len(fields) != 4:
            raise UsageError(f"{source}: expected 'p cnf VARS CLAUSES' as the first non-comment line")
        try:
            variables, clauses = int(fields[2]), int(fields[3])
        except ValueError as error:
            raise UsageError(f"{source}: non-integer DIMACS header") from error
        if variables < 0 or clauses < 0:
            raise UsageError(f"{source}: negative DIMACS header value")
        header_index = index
        break
    if header_index is None:
        raise UsageError(f"{source}: missing DIMACS header")
    lines[header_index] = f"p cnf {variables + 1} {clauses + 1}"
    lines.append(f"{variables + 1} 0")
    destination.write_text("\n".join(lines) + "\n", encoding="utf-8")
    return destination


def certificate_ends_with_empty_clause(path: Path) -> bool:
    try:
        text = path.read_text(encoding="ascii", errors="strict")
    except (OSError, UnicodeDecodeError):
        return False
    for line in reversed(text.splitlines()):
        if line.strip():
            return line.split() == ["0"]
    return False


def tail(text: str, lines: int = 20) -> str:
    rows = [row for row in text.splitlines() if row.strip()]
    return "\n".join(rows[-lines:])


def run_internal(check, cnf: Path, proof: Path) -> tuple[bool, str]:
    try:
        additions, deletions = check(cnf, proof)
    except (OSError, ValueError) as error:
        return False, f"INVALID: {error}"
    return True, f"VERIFIED: {additions} additions, {deletions} deletions"


def run_external(checker: str, executable: Path, cnf: Path, proof: Path, log: Path) -> tuple[bool, str]:
    command = [str(executable), str(cnf), str(proof)]
    try:
        completed = subprocess.run(
            command,
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            text=True,
            encoding="utf-8",
            errors="replace",
            timeout=CHECKER_TIMEOUT,
        )
    except subprocess.TimeoutExpired:
        return False, f"checker timed out after {CHECKER_TIMEOUT:g}s"
    except OSError as error:
        return False, f"cannot run checker: {error}"
    output = completed.stdout or ""
    log.write_text("$ " + " ".join(command) + "\n" + output, encoding="utf-8", errors="replace")
    if checker == "drat-trim":
        verified = re.search(r"^s VERIFIED\s*$", output, re.MULTILINE) is not None
        if completed.returncode == 0 and verified:
            return True, "drat-trim: s VERIFIED"
        return False, f"drat-trim exit {completed.returncode}\n{tail(output)}"
    if completed.returncode == 0:
        return True, "dratify: exit 0"
    return False, f"dratify exit {completed.returncode}\n{tail(output)}"


def verify_certificate(
    checker: str,
    internal_check,
    executable: Path | None,
    cnf: Path,
    proof: Path,
    log: Path,
) -> tuple[bool, str]:
    if not proof.is_file():
        return False, f"certificate is missing: {proof}"
    if not certificate_ends_with_empty_clause(proof):
        return False, "certificate does not end with the empty clause '0'"
    if checker == "internal":
        return run_internal(internal_check, cnf, proof)
    return run_external(checker, executable, cnf, proof, log)


def solve_instance(
    cli: Path,
    cnf: Path,
    stdout: Path,
    stderr: Path,
    budget: int,
    timeout: float | None,
) -> tuple[int | None, str | None]:
    command = [str(cli), "solve", "--drup", "--budget", str(budget)]
    if timeout is not None:
        command.extend(["--timeout-ms", str(int(timeout * 1000))])
    command.append(str(cnf))
    process_timeout = None if timeout is None else timeout + 30.0
    try:
        with stdout.open("wb") as out, stderr.open("wb") as err:
            completed = subprocess.run(
                command,
                stdout=out,
                stderr=err,
                timeout=process_timeout,
                check=False,
            )
    except subprocess.TimeoutExpired:
        return None, f"solver timed out after {process_timeout:g}s; no certificate accepted"
    except OSError as error:
        return None, f"cannot run solver: {error}"
    return completed.returncode, None


def verify_job(
    checker: str,
    internal_check,
    executable: Path | None,
    cli: Path,
    job: Job,
    index: int,
    workdir: Path,
    default_budget: int,
    default_timeout: float | None,
    artifacts: list[Path],
) -> Outcome:
    stem = f"{index:02d}-{safe_stem(job.label)}"
    budget = job.budget if job.budget is not None else default_budget
    timeout = job.timeout if job.timeout is not None else default_timeout
    cnf = job.path
    if not cnf.is_file():
        return Outcome(job, "error", f"CNF not found: {cnf}", solver_exit=None, checker=checker)

    if job.certificate is not None:
        if job.unit_clause:
            return Outcome(job, "error", "a provided certificate cannot be combined with unit_clause")
        proof = job.certificate
        if job.expected == "sat":
            return Outcome(job, "error", "a provided certificate cannot have expected=sat")
        ok, detail = verify_certificate(
            checker, internal_check, executable, cnf, proof, workdir / f"{stem}.{checker}.log"
        )
        artifacts.append(workdir / f"{stem}.{checker}.log")
        if ok:
            return Outcome(job, "pass", f"UNSAT certificate verified ({detail})", solver_exit=None, proof=proof, checker=checker)
        return Outcome(job, "fail", detail, solver_exit=None, proof=proof, checker=checker)

    if job.unit_clause:
        variant = workdir / f"{stem}-unit.cnf"
        make_unit_variant(job.path, variant)
        artifacts.append(variant)
        cnf = variant

    proof = workdir / f"{stem}.drup"
    stdout = workdir / f"{stem}.solver-stdout"
    stderr = workdir / f"{stem}.solver-stderr"
    artifacts.extend([stdout, stderr])
    solver_exit, solver_error = solve_instance(cli, cnf, stdout, stderr, budget, timeout)
    if solver_error is not None:
        return Outcome(job, "fail", solver_error, solver_exit, None, checker)

    if solver_exit == SOLVER_EXIT_UNSAT:
        os.replace(stdout, proof)
        artifacts.append(proof)
        ok, detail = verify_certificate(
            checker, internal_check, executable, cnf, proof, workdir / f"{stem}.{checker}.log"
        )
        artifacts.append(workdir / f"{stem}.{checker}.log")
        if ok:
            return Outcome(job, "pass", f"UNSAT certificate verified ({detail})", solver_exit, proof, checker)
        return Outcome(job, "fail", detail, solver_exit, proof, checker)

    if solver_exit == SOLVER_EXIT_SAT:
        if job.expected in {"sat", "any"}:
            return Outcome(job, "pass", "SAT; no certificate required", solver_exit, None, checker)
        return Outcome(
            job,
            "fail",
            "SAT; expected UNSAT, so no certificate was generated or accepted",
            solver_exit,
            None,
            checker,
        )

    if solver_exit in {0, SOLVER_EXIT_UNKNOWN}:
        reason = "UNKNOWN/timeout; no certificate was generated or accepted"
        try:
            diagnostics = stderr.read_text(encoding="utf-8", errors="replace")
        except OSError:
            diagnostics = ""
        detail = tail(diagnostics)
        if detail:
            reason += f"\n{detail}"
        return Outcome(job, "fail", reason, solver_exit, None, checker)

    return Outcome(job, "fail", f"solver exit {solver_exit}; no certificate accepted", solver_exit, None, checker)


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        description=(
            "Generate DRUP certificates with the native quiescent CLI and verify them "
            "with the internal checker, dratify, or drat-trim."
        )
    )
    parser.add_argument("--checker", choices=CHECKERS, default="internal")
    parser.add_argument("--instance", action="append", metavar="CNF", default=[])
    parser.add_argument("--matrix", type=Path, metavar="JSON")
    parser.add_argument("--cli", metavar="PATH", help="native CLI; defaults to the release build")
    parser.add_argument("--budget", type=int, default=100_000)
    parser.add_argument("--timeout", type=float, help="solver wall-clock limit per instance, in seconds")
    parser.add_argument("--workdir", type=Path, help="directory for generated certificates and logs")
    parser.add_argument("--keep", action="store_true", help="keep generated certificates and logs")
    return parser


def main(argv: list[str] | None = None) -> int:
    for stream in (sys.stdout, sys.stderr):
        try:
            stream.reconfigure(errors="backslashreplace")
        except (AttributeError, ValueError):
            pass
    parser = build_parser()
    args = parser.parse_args(argv)
    if args.budget < 0:
        parser.error("--budget must be non-negative")
    if args.timeout is not None and args.timeout < 0:
        parser.error("--timeout must be non-negative")

    jobs: list[Job] = []
    try:
        if args.matrix is not None:
            jobs.extend(load_matrix(args.matrix))
    except UsageError as error:
        print(f"ERROR: {error}", file=sys.stderr)
        return EXIT_USAGE
    jobs.extend(Job(path=Path(entry).expanduser()) for entry in args.instance)
    if not jobs:
        parser.error("provide at least one --instance or --matrix")

    try:
        cli = resolve_cli(args.cli)
        internal_check = load_internal_checker() if args.checker == "internal" else None
        executable = None if args.checker == "internal" else resolve_external_checker(args.checker)
    except CheckerUnavailable as error:
        print(f"ERROR: {error}", file=sys.stderr)
        return EXIT_USAGE
    except UsageError as error:
        print(f"ERROR: {error}", file=sys.stderr)
        return EXIT_USAGE

    temporary = args.workdir is None
    workdir = Path(tempfile.mkdtemp(prefix="quiescent-certificates-")) if temporary else args.workdir
    try:
        workdir.mkdir(parents=True, exist_ok=True)
    except OSError as error:
        print(f"ERROR: cannot create workdir {workdir}: {error}", file=sys.stderr)
        return EXIT_USAGE

    artifacts: list[Path] = []
    outcomes: list[Outcome] = []
    try:
        for index, job in enumerate(jobs):
            try:
                outcome = verify_job(
                    args.checker,
                    internal_check,
                    executable,
                    cli,
                    job,
                    index,
                    workdir,
                    args.budget,
                    args.timeout,
                    artifacts,
                )
            except UsageError as error:
                outcome = Outcome(job, "error", str(error))
            except OSError as error:
                outcome = Outcome(job, "error", f"I/O error: {error}")
            outcomes.append(outcome)
            prefix = "PASS" if outcome.status == "pass" else "FAIL"
            print(f"[{prefix}] {outcome.job.label}: {outcome.detail}")
            if outcome.status == "pass" and outcome.proof is not None:
                print(f"       certificate: {outcome.proof}")

        passed = sum(1 for outcome in outcomes if outcome.status == "pass")
        failed = len(outcomes) - passed
        summary = {
            "checker": args.checker,
            "cli": str(cli),
            "instances": [
                {
                    "instance": str(outcome.job.path),
                    "name": outcome.job.label,
                    "expected": outcome.job.expected,
                    "status": outcome.status,
                    "solver_exit": outcome.solver_exit,
                    "certificate": str(outcome.proof) if outcome.proof else None,
                    "detail": outcome.detail,
                }
                for outcome in outcomes
            ],
            "passed": passed,
            "failed": failed,
        }
        (workdir / "summary.json").write_text(
            json.dumps(summary, indent=2, ensure_ascii=False) + "\n", encoding="utf-8"
        )
        artifacts.append(workdir / "summary.json")
        print(f"SUMMARY: {passed} passed, {failed} failed, checker={args.checker}, workdir={workdir}")
        return EXIT_OK if failed == 0 else EXIT_FAIL
    finally:
        if args.keep:
            print(f"Kept artifacts under {workdir}")
        elif temporary:
            shutil.rmtree(workdir, ignore_errors=True)
        else:
            for artifact in artifacts:
                try:
                    artifact.unlink()
                except OSError:
                    pass


if __name__ == "__main__":
    sys.exit(main())
