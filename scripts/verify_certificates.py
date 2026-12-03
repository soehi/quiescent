#!/usr/bin/env python3
"""Generate UNSAT certificates with the native CLI and verify them independently.

The CLI must exit 20 (UNSAT) before a certificate is accepted.  Exit 10 (SAT)
does not need a certificate, and exit 0/1 (UNKNOWN or timeout) is never treated
as a valid certificate.  Checker failures make this script exit 1.

Matrix entries may declare which checkers they apply to (`checkers`), the
solver options used to produce the proof (`max_learnts`, `bounded_preprocess`,
`extra_args`, `budget`, `timeout`, `unit_clause`) and the expected solver exit
code (`expected_exit`).  Negative entries only pass when the expected rejection
is observed and no complete certificate is emitted.  A `forged` entry makes the
script generate a valid PHP(7,6) proof, damage one necessary line in a private
work directory, and require the internal checker to reject it.

Entries that describe downloaded SAT Competition instances set `cache_path`
(relative to `--cache`), `sha256` and `bytes`.  Their CNF is resolved from the
cache and checked (existence, size, SHA-256) before any solver runs; a missing
or mismatching file is a usage error (exit 2), never a skip.  `--cache` defaults
to `scripts/fetch_industrial.py`'s `default_cache()`.

Exit codes:
  0  every requested instance matched its expected result and certificate checks passed
  1  a certificate was rejected, an instance returned the wrong result, or a negative case
     emitted a certificate / accepted a forged certificate
  2  usage error, missing native CLI, or missing external checker executable
"""

from __future__ import annotations

import argparse
import hashlib
import importlib.util
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time
from dataclasses import dataclass
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent
CHECK_DRUP = REPO_ROOT / "scripts" / "check_drup.py"
FETCH_INDUSTRIAL = REPO_ROOT / "scripts" / "fetch_industrial.py"
CLI_CANDIDATES = (
    REPO_ROOT / "_build" / "native" / "release" / "build" / "cmd" / "main" / "main.exe",
    REPO_ROOT / "_build" / "native" / "release" / "build" / "cmd" / "main" / "main",
)
CHECKERS = ("internal", "dratify", "drat-trim")
DEFAULT_CHECKERS = CHECKERS
FORGED_MODES = ("truncate", "corrupt")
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
    checkers: tuple[str, ...] = DEFAULT_CHECKERS
    max_learnts: int | None = None
    bounded_preprocess: bool = False
    extra_args: tuple[str, ...] = ()
    expected_exit: int | None = None
    forged: str | None = None
    require_deletions: bool = False
    cache_path: str | None = None
    sha256: str | None = None
    bytes: int | None = None
    gbd_id: str | None = None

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
    deletions: int | None = None
    additions: int | None = None
    elapsed: float | None = None
    proof_bytes: int | None = None
    proof_sha256: str | None = None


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


def load_fetch_module():
    """Load fetch_industrial.py so --cache uses exactly its default rules."""
    if not FETCH_INDUSTRIAL.is_file():
        raise UsageError(f"cache helper is missing: {FETCH_INDUSTRIAL}")
    spec = importlib.util.spec_from_file_location("quiescent_fetch_industrial", FETCH_INDUSTRIAL)
    if spec is None or spec.loader is None:
        raise UsageError(f"cannot load cache helper: {FETCH_INDUSTRIAL}")
    module = importlib.util.module_from_spec(spec)
    try:
        spec.loader.exec_module(module)
    except Exception as error:  # pragma: no cover - defensive import guard
        raise UsageError(f"cannot load cache helper {FETCH_INDUSTRIAL}: {error}") from error
    for attribute in ("default_cache", "sha256"):
        if not hasattr(module, attribute):
            raise UsageError(f"cache helper has no {attribute}(): {FETCH_INDUSTRIAL}")
    return module


def resolve_cache(explicit: str | None, fetch_module) -> Path:
    cache = Path(explicit).expanduser() if explicit else fetch_module.default_cache()
    return cache.expanduser().resolve()


def verify_cache_entries(jobs: list[Job], cache: Path, fetch_module) -> list[str]:
    """Check every cache-backed CNF before the solver runs.

    Returns a list of human-readable problems; an empty list means all entries
    are present with the pinned size and SHA-256.
    """
    problems: list[str] = []
    for job in jobs:
        if job.cache_path is None:
            continue
        cnf = cache / job.cache_path
        if not cnf.is_file():
            problems.append(f"{job.label}: missing {cnf}")
            continue
        size = cnf.stat().st_size
        if job.bytes is not None and size != job.bytes:
            problems.append(f"{job.label}: size mismatch for {cnf}: expected {job.bytes}, got {size}")
            continue
        if job.sha256 is not None:
            actual = fetch_module.sha256(cnf)
            if actual != job.sha256:
                problems.append(
                    f"{job.label}: sha256 mismatch for {cnf}: expected {job.sha256}, got {actual}"
                )
    return problems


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


def parse_checkers(value: object, matrix: Path) -> tuple[str, ...]:
    if value is None:
        return DEFAULT_CHECKERS
    if isinstance(value, str):
        value = [value]
    if not isinstance(value, list) or not value:
        raise UsageError(f"{matrix}: 'checkers' must be a non-empty list of checker names")
    selected: list[str] = []
    for item in value:
        if not isinstance(item, str) or item not in CHECKERS:
            allowed = ", ".join(CHECKERS)
            raise UsageError(f"{matrix}: 'checkers' entries must be one of: {allowed}")
        if item not in selected:
            selected.append(item)
    return tuple(selected)


def parse_forged(value: object, matrix: Path) -> str | None:
    if value is None or value is False:
        return None
    if value is True:
        return "truncate"
    if isinstance(value, str):
        mode = value
    elif isinstance(value, dict):
        unknown = sorted(set(value) - {"mode"})
        if unknown:
            raise UsageError(f"{matrix}: unknown 'forged' keys: {', '.join(unknown)}")
        mode = value.get("mode", "truncate")
    else:
        raise UsageError(f"{matrix}: 'forged' must be a mode string, object, or true")
    if not isinstance(mode, str) or mode not in FORGED_MODES:
        allowed = ", ".join(FORGED_MODES)
        raise UsageError(f"{matrix}: 'forged.mode' must be one of: {allowed}")
    return mode


def parse_job(entry: object, matrix: Path) -> Job:
    if isinstance(entry, str):
        return Job(path=Path(entry).expanduser())
    if not isinstance(entry, dict):
        raise UsageError(f"{matrix}: each matrix entry must be a string or object")
    allowed = {
        "path",
        "expected",
        "name",
        "unit_clause",
        "certificate",
        "budget",
        "timeout",
        "checkers",
        "max_learnts",
        "bounded_preprocess",
        "extra_args",
        "expected_exit",
        "forged",
        "require_deletions",
        "gbd_id",
        "cache_path",
        "sha256",
        "bytes",
    }
    unknown = sorted(set(entry) - allowed)
    if unknown:
        raise UsageError(f"{matrix}: unknown matrix keys: {', '.join(unknown)}")
    path = entry.get("path")
    cache_path = entry.get("cache_path")
    if cache_path is not None and (not isinstance(cache_path, str) or not cache_path):
        raise UsageError(f"{matrix}: 'cache_path' must be a non-empty relative path string")
    if not isinstance(path, str) or not path:
        if cache_path is None:
            raise UsageError(f"{matrix}: entry is missing a string 'path'")
        path = cache_path
    gbd_id = entry.get("gbd_id")
    if gbd_id is not None and (not isinstance(gbd_id, str) or not gbd_id):
        raise UsageError(f"{matrix}: 'gbd_id' must be a non-empty string")
    sha256 = entry.get("sha256")
    if sha256 is not None and (
        not isinstance(sha256, str)
        or len(sha256) != 64
        or any(character not in "0123456789abcdef" for character in sha256.lower())
    ):
        raise UsageError(f"{matrix}: 'sha256' must be a 64-character hex string")
    bytes_value = entry.get("bytes")
    if bytes_value is not None and (
        not isinstance(bytes_value, int) or isinstance(bytes_value, bool) or bytes_value < 0
    ):
        raise UsageError(f"{matrix}: 'bytes' must be a non-negative integer")
    if cache_path is not None:
        if not isinstance(gbd_id, str) or not gbd_id:
            raise UsageError(f"{matrix}: cache entry {path!r} must set 'gbd_id'")
        if sha256 is None or bytes_value is None:
            raise UsageError(
                f"{matrix}: cache entry {path!r} must set both 'sha256' and 'bytes'"
            )
        if entry.get("certificate") is not None or entry.get("unit_clause"):
            raise UsageError(
                f"{matrix}: cache entries cannot combine 'cache_path' with "
                "'certificate' or 'unit_clause'"
            )
    expected = str(entry.get("expected", "unsat")).lower()
    if expected not in {"unsat", "sat", "any"}:
        raise UsageError(f"{matrix}: expected must be unsat, sat, or any")
    name = entry.get("name")
    if name is not None and not isinstance(name, str):
        raise UsageError(f"{matrix}: 'name' must be a string")
    unit_clause = bool(entry.get("unit_clause", False))
    require_deletions = bool(entry.get("require_deletions", False))
    certificate = entry.get("certificate")
    if certificate is not None and not isinstance(certificate, str):
        raise UsageError(f"{matrix}: 'certificate' must be a path string")
    budget = entry.get("budget")
    if budget is not None and (not isinstance(budget, int) or isinstance(budget, bool) or budget < 0):
        raise UsageError(f"{matrix}: 'budget' must be a non-negative integer")
    max_learnts = entry.get("max_learnts")
    if max_learnts is not None and (
        not isinstance(max_learnts, int) or isinstance(max_learnts, bool) or max_learnts < 0
    ):
        raise UsageError(f"{matrix}: 'max_learnts' must be a non-negative integer")
    timeout = entry.get("timeout")
    if timeout is not None:
        if isinstance(timeout, bool) or not isinstance(timeout, (int, float)) or timeout < 0:
            raise UsageError(f"{matrix}: 'timeout' must be a non-negative number of seconds")
        timeout = float(timeout)
    expected_exit = entry.get("expected_exit")
    if expected_exit is not None and (
        not isinstance(expected_exit, int) or isinstance(expected_exit, bool) or expected_exit < 0
    ):
        raise UsageError(f"{matrix}: 'expected_exit' must be a non-negative integer")
    raw_checkers = parse_checkers(entry.get("checkers"), matrix)
    extra = entry.get("extra_args", [])
    if not isinstance(extra, list) or any(not isinstance(item, str) for item in extra):
        raise UsageError(f"{matrix}: 'extra_args' must be a list of strings")
    forged = parse_forged(entry.get("forged"), matrix)
    if not isinstance(entry.get("bounded_preprocess", False), bool):
        raise UsageError(f"{matrix}: 'bounded_preprocess' must be a boolean")

    if certificate is not None and forged is not None:
        raise UsageError(f"{matrix}: 'certificate' cannot be combined with 'forged'")
    if certificate is not None and unit_clause:
        raise UsageError(f"{matrix}: 'certificate' cannot be combined with 'unit_clause'")
    if certificate is not None and expected_exit is not None:
        raise UsageError(f"{matrix}: 'certificate' cannot be combined with 'expected_exit'")
    if forged is not None and unit_clause:
        raise UsageError(f"{matrix}: 'forged' cannot be combined with 'unit_clause'")
    if forged is not None and expected_exit is not None:
        raise UsageError(f"{matrix}: 'forged' cannot be combined with 'expected_exit'")
    if forged is not None and expected == "sat":
        raise UsageError(f"{matrix}: 'forged' requires an UNSAT source instance")
    if forged is not None and raw_checkers != ("internal",):
        raise UsageError(f"{matrix}: 'forged' cases are internal-checker only, got {list(raw_checkers)}")
    if expected_exit is not None:
        if expected == "sat" and expected_exit == SOLVER_EXIT_UNSAT:
            raise UsageError(f"{matrix}: expected=sat cannot use expected_exit=20")
        if expected == "unsat" and expected_exit == SOLVER_EXIT_SAT:
            raise UsageError(f"{matrix}: expected=unsat cannot use expected_exit=10")

    return Job(
        path=Path(path).expanduser(),
        expected=expected,
        name=name,
        unit_clause=unit_clause,
        certificate=Path(certificate).expanduser() if certificate else None,
        budget=budget,
        timeout=timeout,
        checkers=raw_checkers,
        max_learnts=max_learnts,
        bounded_preprocess=bool(entry.get("bounded_preprocess", False)),
        extra_args=tuple(extra),
        expected_exit=expected_exit,
        forged=forged,
        require_deletions=require_deletions,
        cache_path=cache_path,
        sha256=sha256,
        bytes=bytes_value,
        gbd_id=gbd_id,
    )


def load_matrix(path: Path) -> list[Job]:
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError) as error:
        raise UsageError(f"cannot read matrix {path}: {error}") from error
    if isinstance(data, dict):
        entries = data.get("instances", data.get("cases"))
    else:
        entries = data
    if not isinstance(entries, list):
        raise UsageError(f"{path}: expected a JSON list or an object with an 'instances' list")
    jobs = [parse_job(entry, path) for entry in entries]
    # 缓存条目必须与固定清单逐字段一致，避免 gbd_id/path/hash 人工维护漂移。
    cache_jobs = [job for job in jobs if job.gbd_id is not None]
    if cache_jobs:
        manifest_path = Path(__file__).resolve().parent / "sat_competition_manifest.json"
        try:
            manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
        except (OSError, ValueError) as error:
            raise UsageError(
                f"cannot read {manifest_path} for cache-entry validation: {error}"
            ) from error
        by_id = {entry["gbd_id"]: entry for entry in manifest.get("instances", [])}
        for job in cache_jobs:
            entry = by_id.get(job.gbd_id)
            if entry is None:
                raise UsageError(
                    f"{path}: gbd_id {job.gbd_id!r} is not in {manifest_path.name}"
                )
            if job.cache_path != entry.get("path"):
                raise UsageError(
                    f"{path}: cache_path for {job.gbd_id!r} must be "
                    f"{entry.get('path')!r}"
                )
            if job.sha256 != entry.get("sha256") or job.bytes != entry.get("bytes"):
                raise UsageError(
                    f"{path}: sha256/bytes for {job.gbd_id!r} disagree with "
                    f"{manifest_path.name}"
                )
    return jobs


def expected_exit_codes(job: Job) -> frozenset[int]:
    if job.expected_exit is not None:
        return frozenset({job.expected_exit})
    if job.expected == "sat":
        return frozenset({SOLVER_EXIT_SAT})
    if job.expected == "unsat":
        return frozenset({SOLVER_EXIT_UNSAT})
    return frozenset({SOLVER_EXIT_SAT, SOLVER_EXIT_UNSAT})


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


def count_deletion_lines(path: Path) -> int:
    try:
        text = path.read_text(encoding="ascii", errors="strict")
    except (OSError, UnicodeDecodeError):
        return 0
    return sum(1 for line in text.splitlines() if line.split()[:1] == ["d"])


def count_addition_lines(path: Path) -> int:
    try:
        text = path.read_text(encoding="ascii", errors="strict")
    except (OSError, UnicodeDecodeError):
        return 0
    total = 0
    for line in text.splitlines():
        fields = line.split()
        if fields and fields[0] not in {"d", "c"}:
            total += 1
    return total


def file_sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for block in iter(lambda: handle.read(1 << 20), b""):
            digest.update(block)
    return digest.hexdigest()


def damage_certificate(source: Path, destination: Path, mode: str) -> Path:
    """Write a deliberately invalid copy of a valid certificate.

    `truncate` drops the final empty clause.  `corrupt` replaces the final empty
    clause with a non-empty clause.  Both destroy a necessary line and must be
    rejected by a sound checker.
    """
    try:
        lines = source.read_text(encoding="ascii").splitlines()
    except (OSError, UnicodeDecodeError) as error:
        raise UsageError(f"cannot read generated certificate {source}: {error}") from error
    while lines and not lines[-1].strip():
        lines.pop()
    if not lines or lines[-1].split() != ["0"]:
        raise UsageError(f"generated certificate {source} does not end with the empty clause")
    if mode == "truncate":
        lines.pop()
        destination.write_text("\n".join(lines) + ("\n" if lines else ""), encoding="ascii")
    elif mode == "corrupt":
        lines[-1] = "1 0"
        destination.write_text("\n".join(lines) + "\n", encoding="ascii")
    else:  # pragma: no cover - parse_forged already restricts modes
        raise UsageError(f"unknown forged mode: {mode}")
    return destination


def tail(text: str, lines: int = 20) -> str:
    rows = [row for row in text.splitlines() if row.strip()]
    return "\n".join(rows[-lines:])


def run_internal(check, cnf: Path, proof: Path) -> tuple[bool, str, int | None, int | None]:
    try:
        additions, deletions = check(cnf, proof)
    except (OSError, ValueError) as error:
        return False, f"INVALID: {error}", None, None
    return True, f"VERIFIED: {additions} additions, {deletions} deletions", additions, deletions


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
) -> tuple[bool, str, int | None, int | None]:
    if not proof.is_file():
        return False, f"certificate is missing: {proof}", None, None
    if not certificate_ends_with_empty_clause(proof):
        return False, "certificate does not end with the empty clause '0'", None, None
    if checker == "internal":
        return run_internal(internal_check, cnf, proof)
    ok, detail = run_external(checker, executable, cnf, proof, log)
    return ok, detail, None, None


def solve_instance(
    cli: Path,
    cnf: Path,
    stdout: Path,
    stderr: Path,
    budget: int,
    timeout: float | None,
    max_learnts: int | None = None,
    extra_args: tuple[str, ...] = (),
    bounded_preprocess: bool = False,
) -> tuple[int | None, str | None]:
    command = [str(cli), "solve", "--drup", "--budget", str(budget)]
    if max_learnts is not None:
        command.extend(["--max-learnts", str(max_learnts)])
    if timeout is not None:
        command.extend(["--timeout-ms", str(int(timeout * 1000))])
    if bounded_preprocess:
        command.append("--bounded-preprocess")
    command.extend(extra_args)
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


def stdout_holds_complete_certificate(stdout: Path) -> bool:
    return stdout.is_file() and certificate_ends_with_empty_clause(stdout)


def verify_forged(
    job: Job,
    internal_check,
    cli: Path,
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
    source_proof = workdir / f"{stem}-source.drup"
    forged_proof = workdir / f"{stem}-forged-{job.forged}.drup"
    stdout = workdir / f"{stem}.solver-stdout"
    stderr = workdir / f"{stem}.solver-stderr"
    for stale in (source_proof, forged_proof, stdout, stderr):
        try:
            stale.unlink()
        except OSError:
            pass
    artifacts.extend([stdout, stderr])
    solver_exit, solver_error = solve_instance(
        cli,
        cnf,
        stdout,
        stderr,
        budget,
        timeout,
        max_learnts=job.max_learnts,
        extra_args=job.extra_args,
    )
    if solver_error is not None:
        return Outcome(job, "fail", solver_error, solver_exit, None, "internal")
    if solver_exit != SOLVER_EXIT_UNSAT:
        return Outcome(
            job,
            "fail",
            f"forged baseline requires solver exit 20, got {solver_exit}; no forged check performed",
            solver_exit,
            None,
            "internal",
        )
    os.replace(stdout, source_proof)
    artifacts.append(source_proof)
    if not certificate_ends_with_empty_clause(source_proof):
        return Outcome(
            job,
            "fail",
            "forged baseline certificate does not end with the empty clause",
            solver_exit,
            source_proof,
            "internal",
        )
    ok, detail, _, _ = run_internal(internal_check, cnf, source_proof)
    if not ok:
        return Outcome(
            job,
            "fail",
            f"forged baseline certificate failed internal check: {detail}",
            solver_exit,
            source_proof,
            "internal",
        )
    damage_certificate(source_proof, forged_proof, job.forged or "truncate")
    artifacts.append(forged_proof)
    try:
        additions, deletions = internal_check(cnf, forged_proof)
    except (OSError, ValueError) as error:
        return Outcome(
            job,
            "pass",
            f"forged certificate rejected: {error}",
            solver_exit,
            source_proof,
            "internal",
            count_deletion_lines(source_proof),
        )
    return Outcome(
        job,
        "fail",
        f"internal checker accepted forged certificate "
        f"({additions} additions, {deletions} deletions)",
        solver_exit,
        forged_proof,
        "internal",
    )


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

    if job.forged is not None:
        if checker != "internal":
            return Outcome(job, "error", "forged cases are internal-checker only", solver_exit=None, checker=checker)
        return verify_forged(
            job, internal_check, cli, index, workdir, default_budget, default_timeout, artifacts
        )

    if job.certificate is not None:
        proof = job.certificate
        if job.expected == "sat":
            return Outcome(job, "error", "a provided certificate cannot have expected=sat")
        deliverables = [workdir / f"{stem}.{checker}.log"]
        ok, detail, additions, _ = verify_certificate(
            checker, internal_check, executable, cnf, proof, deliverables[0]
        )
        artifacts.extend(deliverables)
        deletions = count_deletion_lines(proof)
        if ok and job.require_deletions and deletions == 0:
            return Outcome(
                job,
                "fail",
                "certificate verified but contains no deletion lines (require_deletions)",
                None,
                proof,
                checker,
                deletions,
                additions,
            )
        if ok:
            return Outcome(
                job,
                "pass",
                f"UNSAT certificate verified ({detail}); {deletions} deletion lines",
                solver_exit=None,
                proof=proof,
                checker=checker,
                deletions=deletions,
                additions=additions,
            )
        return Outcome(
            job,
            "fail",
            detail,
            solver_exit=None,
            proof=proof,
            checker=checker,
            deletions=deletions,
            additions=additions,
        )

    if job.unit_clause:
        variant = workdir / f"{stem}-unit.cnf"
        make_unit_variant(job.path, variant)
        artifacts.append(variant)
        cnf = variant

    proof = workdir / f"{stem}.drup"
    stdout = workdir / f"{stem}.solver-stdout"
    stderr = workdir / f"{stem}.solver-stderr"
    for stale in (proof, stdout, stderr):
        try:
            stale.unlink()
        except OSError:
            pass
    artifacts.extend([stdout, stderr])
    solver_exit, solver_error = solve_instance(
        cli,
        cnf,
        stdout,
        stderr,
        budget,
        timeout,
        max_learnts=job.max_learnts,
        extra_args=job.extra_args,
        bounded_preprocess=job.bounded_preprocess,
    )
    if solver_error is not None:
        return Outcome(job, "fail", solver_error, solver_exit, None, checker)

    expected = expected_exit_codes(job)
    if solver_exit not in expected:
        expected_text = ", ".join(str(code) for code in sorted(expected))
        detail = f"solver exit {solver_exit}; expected {expected_text}"
        if solver_exit == SOLVER_EXIT_UNSAT:
            unexpected = workdir / f"{stem}-unexpected.drup"
            try:
                os.replace(stdout, unexpected)
                artifacts.append(unexpected)
                detail += f"; unexpected certificate retained at {unexpected.name}"
            except OSError:
                detail += "; unexpected UNSAT exit"
        elif stdout_holds_complete_certificate(stdout):
            detail += "; complete certificate found on stdout"
        return Outcome(job, "fail", detail, solver_exit, None, checker)

    if solver_exit == SOLVER_EXIT_UNSAT:
        os.replace(stdout, proof)
        artifacts.append(proof)
        deletions = count_deletion_lines(proof)
        if job.require_deletions and deletions == 0:
            return Outcome(
                job,
                "fail",
                "certificate has no deletion lines but require_deletions is set",
                solver_exit,
                proof,
                checker,
                deletions,
            )
        ok, detail, additions, _ = verify_certificate(
            checker, internal_check, executable, cnf, proof, workdir / f"{stem}.{checker}.log"
        )
        artifacts.append(workdir / f"{stem}.{checker}.log")
        if ok:
            return Outcome(
                job,
                "pass",
                f"UNSAT certificate verified ({detail}); {deletions} deletion lines",
                solver_exit,
                proof,
                checker,
                deletions,
                additions,
            )
        return Outcome(
            job,
            "fail",
            detail,
            solver_exit,
            proof,
            checker,
            deletions,
            additions,
        )

    if solver_exit == SOLVER_EXIT_SAT:
        if stdout_holds_complete_certificate(stdout):
            return Outcome(
                job,
                "fail",
                "SAT result unexpectedly emitted a complete certificate",
                solver_exit,
                None,
                checker,
            )
        return Outcome(job, "pass", "SAT; no certificate required", solver_exit, None, checker, 0)

    # Expected non-solving exit (UNKNOWN/timeout or usage rejection).
    if stdout_holds_complete_certificate(stdout):
        return Outcome(
            job,
            "fail",
            f"expected exit {solver_exit} but stdout contains a complete certificate",
            solver_exit,
            None,
            checker,
        )
    detail = f"expected exit {solver_exit}; no certificate emitted"
    try:
        diagnostics = stderr.read_text(encoding="utf-8", errors="replace")
    except OSError:
        diagnostics = ""
    diagnostic_tail = tail(diagnostics, 4)
    if diagnostic_tail:
        detail += f"\n{diagnostic_tail}"
    if stdout.is_file():
        size = stdout.stat().st_size
        if size:
            detail += f"\n[{size} bytes of partial solver output retained; no empty clause]"
    return Outcome(job, "pass", detail, solver_exit, None, checker, 0)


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
    parser.add_argument(
        "--cache",
        type=Path,
        metavar="DIR",
        help=(
            "SAT Competition instance cache for matrix entries with cache_path; "
            "defaults to fetch_industrial.default_cache()"
        ),
    )
    parser.add_argument("--workdir", type=Path, help="directory for generated certificates and logs")
    parser.add_argument("--keep", action="store_true", help="keep generated certificates and logs")
    return parser


def main(argv: list[str] | None = None) -> int:
    for stream in (sys.stdout, sys.stderr):
        try:
            stream.reconfigure(encoding="utf-8", errors="backslashreplace")
        except (AttributeError, ValueError):
            pass
    parser = build_parser()
    args = parser.parse_args(argv)
    if args.budget < 0:
        parser.error("--budget must be non-negative")
    if args.timeout is not None and args.timeout < 0:
        parser.error("--timeout must be non-negative")

    matrix_jobs: list[Job] = []
    try:
        if args.matrix is not None:
            matrix_jobs.extend(load_matrix(args.matrix))
    except UsageError as error:
        print(f"ERROR: {error}", file=sys.stderr)
        return EXIT_USAGE

    cache: Path | None = None
    cache_jobs = [job for job in matrix_jobs if job.cache_path is not None]
    if cache_jobs or args.cache is not None:
        try:
            fetch_module = load_fetch_module()
            cache = resolve_cache(str(args.cache) if args.cache is not None else None, fetch_module)
            for job in cache_jobs:
                # parse_job guarantees cache_path is a non-empty string.
                job.path = cache / (job.cache_path or "")
            problems = verify_cache_entries(cache_jobs, cache, fetch_module)
        except UsageError as error:
            print(f"ERROR: {error}", file=sys.stderr)
            return EXIT_USAGE
        except OSError as error:
            print(f"ERROR: cannot verify cache {cache}: {error}", file=sys.stderr)
            return EXIT_USAGE
        if problems:
            print(f"ERROR: cache verification failed (cache={cache}):", file=sys.stderr)
            for problem in problems:
                print(f"  {problem}", file=sys.stderr)
            return EXIT_USAGE

    applicable = [job for job in matrix_jobs if args.checker in job.checkers]
    skipped = [job for job in matrix_jobs if args.checker not in job.checkers]
    jobs = list(applicable)
    jobs.extend(Job(path=Path(entry).expanduser()) for entry in args.instance)
    if not jobs:
        if skipped:
            print(
                f"ERROR: no matrix cases apply to checker '{args.checker}' in {args.matrix}",
                file=sys.stderr,
            )
            return EXIT_USAGE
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

    for job in skipped:
        print(f"[SKIP] {job.label}: checkers={','.join(job.checkers)}")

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
            started = time.perf_counter()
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
            outcome.elapsed = time.perf_counter() - started
            if outcome.proof is not None and outcome.proof.is_file():
                outcome.proof_bytes = outcome.proof.stat().st_size
                outcome.proof_sha256 = file_sha256(outcome.proof)
            outcomes.append(outcome)
            prefix = "PASS" if outcome.status == "pass" else "FAIL"
            print(f"[{prefix}] {outcome.job.label}: {outcome.detail}")
            if outcome.proof is not None and outcome.proof.is_file():
                deleted = (
                    outcome.deletions
                    if outcome.deletions is not None
                    else count_deletion_lines(outcome.proof)
                )
                added = (
                    outcome.additions
                    if outcome.additions is not None
                    else count_addition_lines(outcome.proof)
                )
                size = (
                    outcome.proof_bytes
                    if outcome.proof_bytes is not None
                    else outcome.proof.stat().st_size
                )
                digest = outcome.proof_sha256 or file_sha256(outcome.proof)
                print(
                    f"       certificate: {outcome.proof} ({size} bytes, sha256 {digest}, "
                    f"{added} additions, {deleted} deletions)"
                )
            print(f"       timing: {outcome.elapsed:.2f}s")

        passed = sum(1 for outcome in outcomes if outcome.status == "pass")
        failed = len(outcomes) - passed
        instances = [
            {
                "instance": str(outcome.job.path),
                "name": outcome.job.label,
                "expected": outcome.job.expected,
                "expected_exit": (
                    outcome.job.expected_exit
                    if outcome.job.expected_exit is not None
                    else sorted(expected_exit_codes(outcome.job))
                ),
                "checkers": list(outcome.job.checkers),
                "status": outcome.status,
                "solver_exit": outcome.solver_exit,
                "certificate": str(outcome.proof) if outcome.proof else None,
                "certificate_bytes": outcome.proof_bytes,
                "certificate_sha256": outcome.proof_sha256,
                "additions": outcome.additions,
                "deletions": outcome.deletions,
                "elapsed_seconds": round(outcome.elapsed, 3) if outcome.elapsed is not None else None,
                "gbd_id": outcome.job.gbd_id,
                "cache_path": outcome.job.cache_path,
                "detail": outcome.detail,
            }
            for outcome in outcomes
        ]
        summary = {
            "checker": args.checker,
            "cli": str(cli),
            "matrix": str(args.matrix) if args.matrix else None,
            "cache": str(cache) if cache is not None else None,
            "instances": instances,
            "passed": passed,
            "failed": failed,
            "skipped": len(skipped),
            "skipped_cases": [
                {"name": job.label, "instance": str(job.path), "checkers": list(job.checkers)}
                for job in skipped
            ],
        }
        (workdir / "summary.json").write_text(
            json.dumps(summary, indent=2, ensure_ascii=False) + "\n", encoding="utf-8"
        )
        artifacts.append(workdir / "summary.json")
        print(
            f"SUMMARY: {passed} passed, {failed} failed, {len(skipped)} skipped, "
            f"checker={args.checker}, workdir={workdir}"
        )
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
