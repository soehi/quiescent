#!/usr/bin/env python3
"""PERF-11 gap-instance measurement harness (no third-party dependencies).

Fixed gap set: the 5 instances that MiniSat22 solves within 5 s but quiescent
does not. This script:

  1. reads the pinned manifest ``scripts/sat_competition_manifest.json`` and
     locates the 5 target instances in the local cache;
  2. re-verifies each cached file against the manifest SHA-256 (and byte size);
  3. runs the quiescent CLI ``solve --budget N --timeout-ms M --json`` several
     times per instance, records status / conflicts / propagations / decisions /
     wall_ms / peak RSS, keeps every raw run and a median summary;
  4. optionally runs the temporary instrumented probe CLI to capture the PROF
     counters (propagate/analyze/minimize/reduce time, watch visits, ...);
  5. optionally compares against python-sat ``Minisat22`` on the same machine,
     same 5 s budget, reporting conflicts/s, propagations/s and PAR-2.

The core path uses only the standard library. python-sat is imported lazily and
only when ``--minisat`` is requested; if it is unavailable the comparison is
reported as "unavailable" and the rest still runs.

Usage:
    python scripts/profile_gap.py                       # measure release CLI
    python scripts/profile_gap.py --probe-cli PATH      # also collect PROF
    python scripts/profile_gap.py --minisat             # + MiniSat22 compare
    python scripts/profile_gap.py --reps 3 --budget 100000 --timeout-ms 5000

Outputs (default under ``.graph/evidence/PERF-11/raw``):
    <instance>.run<N>.json   one file per run
    summary.json             aggregated medians + provenance
    table.md                 human-readable markdown table
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import platform
import statistics
import subprocess
import sys
import threading
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
MANIFEST = ROOT / "scripts" / "sat_competition_manifest.json"

# Fixed gap set (contract): do not add or replace instances.
TARGETS = [
    "AProVE09-05.cnf",
    "AProVE09-07.cnf",
    "countbitssrl016.cnf",
    "queen8-8-9.cnf",
    "mdp-28-14-sat.cnf",
]


def default_cache() -> Path:
    env = os.environ.get("QUIESCENT_INDUSTRIAL_CACHE")
    if env:
        return Path(env)
    if os.name == "nt":
        base = os.environ.get("LOCALAPPDATA") or str(Path.home() / "AppData" / "Local")
        return Path(base) / "quiescent-sat-competition"
    return Path.home() / ".cache" / "quiescent-sat-competition"


def default_cli() -> Path:
    exe = "main.exe" if os.name == "nt" else "main"
    return ROOT / "_build" / "native" / "release" / "build" / "cmd" / "main" / exe


def load_manifest() -> dict:
    with MANIFEST.open("r", encoding="utf-8") as fh:
        return json.load(fh)


def entry_by_name(manifest: dict, name: str) -> dict:
    for entry in manifest["instances"]:
        if entry["name"] == name:
            return entry
    raise KeyError(name)


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as fh:
        for chunk in iter(lambda: fh.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def verify_instance(entry: dict, cache: Path) -> Path:
    """Return the cached CNF path after checking size + SHA-256."""
    path = cache / entry["path"]
    if not path.is_file():
        raise FileNotFoundError(f"missing cached instance: {path}")
    size = path.stat().st_size
    if size != entry["bytes"]:
        raise ValueError(f"size mismatch for {path}: {size} != {entry['bytes']}")
    digest = sha256_file(path)
    if digest != entry["sha256"]:
        raise ValueError(
            f"SHA-256 mismatch for {path}: {digest} != {entry['sha256']}"
        )
    return path


def parse_prof(stderr: str) -> dict | None:
    for line in stderr.splitlines():
        line = line.strip()
        if line.startswith("PROF "):
            try:
                return json.loads(line[len("PROF "):])
            except json.JSONDecodeError:
                return None
    return None


def run_once(cli: Path, path: Path, budget: int, timeout_ms: int) -> dict:
    cmd = [
        str(cli),
        "solve",
        "--budget",
        str(budget),
        "--timeout-ms",
        str(timeout_ms),
        "--json",
        str(path),
    ]
    start = time.perf_counter()
    proc = subprocess.run(cmd, capture_output=True, text=True, encoding="utf-8")
    wall_ms = (time.perf_counter() - start) * 1000.0
    payload = None
    for line in proc.stdout.splitlines():
        line = line.strip()
        if line.startswith("{"):
            try:
                payload = json.loads(line)
            except json.JSONDecodeError:
                payload = None
    if payload is None:
        raise RuntimeError(
            f"no JSON from CLI (exit {proc.returncode}); stderr={proc.stderr[:400]!r}"
        )
    stats = payload.get("stats", {})
    record = {
        "exit_code": proc.returncode,
        "result": payload.get("result"),
        "reason": payload.get("reason"),
        "status": payload.get("result"),
        "conflicts": stats.get("conflicts"),
        "propagations": stats.get("propagations"),
        "decisions": stats.get("decisions"),
        "restarts": stats.get("restarts"),
        "learnt_clauses": stats.get("learnt_clauses"),
        "deleted_clauses": stats.get("deleted_clauses"),
        "peak_learnt_clauses": stats.get("peak_learnt_clauses"),
        "peak_rss_kb": payload.get("peak_rss_kb"),
        "wall_ms": round(wall_ms, 3),
    }
    prof = parse_prof(proc.stderr)
    if prof is not None:
        record["prof"] = prof
    return record


def median(values):
    vals = [v for v in values if v is not None]
    return statistics.median(vals) if vals else None


def aggregate_release(name: str, entry: dict, runs: list[dict], timeout_ms: int) -> dict:
    """Aggregate ONLY the release-CLI runs (probe runs excluded).

    Keeping release and probe aggregates separate avoids mixing the
    instrumented build's wall/conflict numbers into Table 1 (which must be
    release-only, integer medians over 3 runs).
    """
    walls = [r["wall_ms"] for r in runs]
    conflicts = [r["conflicts"] for r in runs]
    statuses = [r["status"] for r in runs]
    solved = all(s in ("sat", "unsat") for s in statuses)
    # PAR-2 per instance at this timeout: solved -> wall seconds, else 2*timeout.
    par2_s = (median(walls) / 1000.0) if solved else (2.0 * timeout_ms / 1000.0)
    return {
        "name": name,
        "sha256": entry["sha256"],
        "bytes": entry["bytes"],
        "variables": entry.get("variables"),
        "clauses": entry.get("clauses"),
        "runs": len(runs),
        "statuses": statuses,
        "wall_ms_median": round(median(walls), 3) if median(walls) is not None else None,
        "wall_ms_min": round(min(walls), 3),
        "wall_ms_max": round(max(walls), 3),
        "conflicts_median": median(conflicts),
        "propagations_median": median([r["propagations"] for r in runs]),
        "decisions_median": median([r["decisions"] for r in runs]),
        "restarts_median": median([r["restarts"] for r in runs]),
        "peak_rss_kb_median": median([r["peak_rss_kb"] for r in runs]),
        "peak_learnt_clauses_median": median([r["peak_learnt_clauses"] for r in runs]),
        "conflicts_per_s": round(
            (median(conflicts) / (median(walls) / 1000.0)), 1
        )
        if conflicts and median(conflicts) and median(walls)
        else None,
        "par2_s": round(par2_s, 3),
    }


def aggregate_probe(runs: list[dict]) -> dict:
    """Aggregate ONLY the instrumented-probe runs (median over its repetitions)."""
    profs = [r["prof"] for r in runs if "prof" in r]
    if not profs:
        return {}
    keys = sorted(profs[0].keys())
    prof_med = {k: median([p.get(k) for p in profs]) for k in keys}
    walls = [r["wall_ms"] for r in runs]
    secs = (median(walls) / 1000.0) if median(walls) else None
    agg = {
        "runs": len(profs),
        "wall_ms_median": round(median(walls), 3) if median(walls) else None,
        "conflicts_median": median([r["conflicts"] for r in runs]),
        "prof_median": prof_med,
    }
    if secs:
        if prof_med.get("implications"):
            agg["implications_per_s"] = round(prof_med["implications"] / secs, 1)
        if prof_med.get("watch_visits"):
            agg["watch_visits_per_s"] = round(prof_med["watch_visits"] / secs, 1)
    return agg


# ----------------------------------------------------------------------------
# Optional MiniSat22 comparison
# ----------------------------------------------------------------------------
def read_dimacs(path: Path):
    nvars = 0
    clauses = []
    with path.open("r", encoding="utf-8", errors="ignore") as fh:
        for line in fh:
            line = line.strip()
            if not line or line[0] in "c%0":
                if line.startswith("%"):
                    break
                continue
            if line.startswith("p"):
                parts = line.split()
                nvars = int(parts[2])
                continue
            lits = [int(x) for x in line.split() if x not in ("", "0")]
            if lits:
                clauses.append(lits)
    return nvars, clauses


def minisat_compare(paths: dict[str, Path], timeout_ms: int) -> dict:
    try:
        from pysat.solvers import Minisat22  # type: ignore
    except Exception as exc:  # noqa: BLE001
        return {"available": False, "error": f"python-sat unavailable: {exc}"}
    import pysat  # type: ignore

    rows = []
    for name, path in paths.items():
        try:
            _, clauses = read_dimacs(path)
            solver = Minisat22(bootstrap_with=clauses, use_timer=True)
            # python-sat's Minisat22 honours a time limit only through
            # solve_limited(expect_interrupt=True) + interrupt() from a timer
            # thread; there is no time_budget= keyword on this binding.
            timer = threading.Timer(timeout_ms / 1000.0, solver.interrupt)
            timer.start()
            start = time.perf_counter()
            try:
                res = solver.solve_limited(expect_interrupt=True)
            finally:
                timer.cancel()
            wall_ms = (time.perf_counter() - start) * 1000.0
            stats = solver.accum_stats()
            solver.delete()
        except Exception as exc:  # noqa: BLE001
            rows.append({"name": name, "status": "error", "error": str(exc)})
            continue
        status = "sat" if res is True else "unsat" if res is False else "unknown"
        solved = status in ("sat", "unsat")
        par2_s = (wall_ms / 1000.0) if solved else (2.0 * timeout_ms / 1000.0)
        conflicts = stats.get("conflicts", 0)
        props = stats.get("propagations", 0)
        rows.append(
            {
                "name": name,
                "status": status,
                "interrupted": res is None,
                "wall_ms": round(wall_ms, 3),
                "conflicts": conflicts,
                "propagations": props,
                "decisions": stats.get("decisions", 0),
                "conflicts_per_s": round(conflicts / (wall_ms / 1000.0), 1)
                if wall_ms > 0
                else None,
                "propagations_per_s": round(props / (wall_ms / 1000.0), 1)
                if wall_ms > 0
                else None,
                "par2_s": round(par2_s, 3),
            }
        )
    return {
        "available": True,
        "version": getattr(pysat, "__version__", "unknown"),
        "solver": "Minisat22",
        "rows": rows,
        "par2_sum_s": round(sum(r.get("par2_s", 2.0 * timeout_ms / 1000.0) for r in rows), 3),
    }


def fmt(v):
    if v is None:
        return "-"
    if isinstance(v, float):
        return f"{v:,.1f}"
    if isinstance(v, int):
        return f"{v:,}"
    return str(v)


def render_table(summary: dict) -> str:
    lines = []
    lines.append("# PERF-11 5-instance gap measurement (release CLI)\n")
    prov = summary["provenance"]
    lines.append(
        f"- CLI: `{prov['cli']}`\n- platform: {prov['platform']}\n"
        f"- budget={prov['budget']}, timeout_ms={prov['timeout_ms']}, "
        f"reps={prov['reps']}\n- manifest SHA-256: `{prov['manifest_sha256']}`\n"
    )
    lines.append(
        "| instance | status | conflicts | propagations | decisions | wall_ms(med) "
        "| conflicts/s | RSS KB | PAR-2 s |"
    )
    lines.append("| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |")
    for a in summary["instances"]:
        st = a["statuses"][0] if len(set(a["statuses"])) == 1 else "/".join(
            sorted(set(a["statuses"]))
        )
        lines.append(
            f"| {a['name']} | {st} | {fmt(a['conflicts_median'])} | "
            f"{fmt(a['propagations_median'])} | {fmt(a['decisions_median'])} | "
            f"{fmt(a['wall_ms_median'])} | {fmt(a['conflicts_per_s'])} | "
            f"{fmt(a['peak_rss_kb_median'])} | {fmt(a['par2_s'])} |"
        )
    if any(a.get("probe") for a in summary["instances"]):
        lines.append("\n## Probe (instrumented) phase split (probe runs only)\n")
        lines.append(
            "| instance | probe_wall_ms | propagate_ms | analyze_ms | minimize_ms | "
            "reduce_ms | cancel_ms | watch_visits | repl_scan | implications | "
            "watch_appends | watch_grows | cancel_calls |"
        )
        lines.append(
            "| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: "
            "| ---: | ---: | ---: |"
        )
        for a in summary["instances"]:
            probe = a.get("probe") or {}
            p = probe.get("prof_median")
            if not p:
                continue
            lines.append(
                f"| {a['name']} | {fmt(probe.get('wall_ms_median'))} | "
                f"{p.get('propagate_us',0)/1000:.1f} | "
                f"{p.get('analyze_us',0)/1000:.1f} | {p.get('minimize_us',0)/1000:.1f} | "
                f"{p.get('reduce_us',0)/1000:.1f} | {p.get('cancel_us',0)/1000:.1f} | "
                f"{fmt(p.get('watch_visits'))} | {fmt(p.get('repl_scan'))} | "
                f"{fmt(p.get('implications'))} | {fmt(p.get('watch_appends'))} | "
                f"{fmt(p.get('watch_grows'))} | {fmt(p.get('cancel_calls'))} |"
            )
    if any(a.get("floor_wall_ms_median") is not None for a in summary["instances"]):
        lines.append("\n## Parse / preprocess / startup floor (release, budget=0)\n")
        lines.append("| instance | floor_ms_median | floor_ms_runs |")
        lines.append("| --- | ---: | --- |")
        for a in summary["instances"]:
            if a.get("floor_wall_ms_median") is None:
                continue
            runs_str = " / ".join(f"{x:.1f}" for x in a.get("floor_runs", []))
            lines.append(
                f"| {a['name']} | {fmt(a['floor_wall_ms_median'])} | {runs_str} |"
            )
    ms = summary.get("minisat")
    if ms is not None:
        lines.append("\n## MiniSat22 comparison (same machine, 5 s budget)\n")
        if not ms.get("available"):
            lines.append(f"- unavailable: {ms.get('error')}")
        else:
            lines.append(
                "| instance | status | conflicts | propagations | wall_ms | "
                "conflicts/s | propagations/s | PAR-2 s |"
            )
            lines.append("| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |")
            for r in ms["rows"]:
                if r.get("status") == "error":
                    lines.append(f"| {r['name']} | error | - | - | - | - | - | - |")
                    continue
                st = r["status"] + ("*" if r.get("interrupted") else "")
                lines.append(
                    f"| {r['name']} | {st} | {fmt(r['conflicts'])} | "
                    f"{fmt(r['propagations'])} | {fmt(r['wall_ms'])} | "
                    f"{fmt(r['conflicts_per_s'])} | {fmt(r['propagations_per_s'])} | "
                    f"{fmt(r['par2_s'])} |"
                )
            lines.append(
                "\n- `*` = interrupted at the 5 s wall limit (no answer). "
                "PAR-2 for interrupted = 2×timeout."
            )
            lines.append(f"\n- MiniSat22 PAR-2 sum: {ms['par2_sum_s']} s")
            q = summary["par2_sum_s"]
            if q is not None:
                lines.append(f"- quiescent PAR-2 sum: {q} s")
    return "\n".join(lines) + "\n"


def main(argv=None) -> int:
    ap = argparse.ArgumentParser(description="PERF-11 gap-instance measurement")
    ap.add_argument("--cli", type=Path, default=default_cli(), help="quiescent CLI path")
    ap.add_argument("--probe-cli", type=Path, default=None, help="instrumented probe CLI")
    ap.add_argument("--cache", type=Path, default=default_cache(), help="instance cache dir")
    ap.add_argument("--reps", type=int, default=3)
    ap.add_argument("--budget", type=int, default=100000)
    ap.add_argument("--timeout-ms", type=int, default=5000)
    ap.add_argument("--out-dir", type=Path, default=ROOT / ".graph/evidence/PERF-11/raw")
    ap.add_argument("--minisat", action="store_true", help="compare with Minisat22 if pysat present")
    ap.add_argument("--json", dest="json_stdout", action="store_true", help="print summary JSON to stdout")
    args = ap.parse_args(argv)

    manifest = load_manifest()
    manifest_sha = sha256_file(MANIFEST)

    # Locate + verify the fixed 5 instances.
    entries = {name: entry_by_name(manifest, name) for name in TARGETS}
    paths = {name: verify_instance(entries[name], args.cache) for name in TARGETS}
    print(f"[verify] {len(TARGETS)} instances SHA-256 OK", file=sys.stderr)

    if not args.cli.is_file():
        print(f"error: CLI not found: {args.cli}", file=sys.stderr)
        print("build it: moon build --target native --release", file=sys.stderr)
        return 2

    args.out_dir.mkdir(parents=True, exist_ok=True)

    summary = {
        "provenance": {
            "cli": str(args.cli.resolve()),
            "cli_sha256": sha256_file(args.cli),
            "probe_cli": str(args.probe_cli.resolve()) if args.probe_cli else None,
            "probe_cli_sha256": sha256_file(args.probe_cli) if args.probe_cli else None,
            "platform": platform.platform(),
            "budget": args.budget,
            "timeout_ms": args.timeout_ms,
            "reps": args.reps,
            "manifest": str(MANIFEST.resolve()),
            "manifest_sha256": manifest_sha,
            "generated_at": time.strftime("%Y-%m-%dT%H:%M:%S%z"),
        },
        "instances": [],
    }

    for name in TARGETS:
        entry = entries[name]
        path = paths[name]
        release_runs = []
        probe_runs = []
        for rep in range(1, args.reps + 1):
            rec = run_once(args.cli, path, args.budget, args.timeout_ms)
            rec["rep"] = rep
            rec["instance"] = name
            release_runs.append(rec)
            (args.out_dir / f"{name}.run{rep}.json").write_text(
                json.dumps(rec, ensure_ascii=False, indent=2), encoding="utf-8"
            )
        # Optional probe pass (same budget/timeout) to capture PROF counters.
        if args.probe_cli and args.probe_cli.is_file():
            for rep in range(1, args.reps + 1):
                prec = run_once(args.probe_cli, path, args.budget, args.timeout_ms)
                prec["rep"] = rep
                prec["instance"] = name
                prec["engine"] = "probe"
                probe_runs.append(prec)
                (args.out_dir / f"{name}.probe{rep}.json").write_text(
                    json.dumps(prec, ensure_ascii=False, indent=2), encoding="utf-8"
                )
        # Parse/preprocess/startup floor: budget=0 still parses + preprocesses
        # + does root propagation, so its wall time is the non-search baseline.
        floor_runs = []
        for rep in range(1, args.reps + 1):
            frec = run_once(args.cli, path, 0, args.timeout_ms)
            frec["rep"] = rep
            frec["instance"] = name
            frec["budget"] = 0
            floor_runs.append(frec)
            (args.out_dir / f"{name}.floor{rep}.json").write_text(
                json.dumps(frec, ensure_ascii=False, indent=2), encoding="utf-8"
            )
        # Table 1 is release-only; the instrumented build is reported separately.
        agg = aggregate_release(name, entry, release_runs, args.timeout_ms)
        agg["floor_wall_ms_median"] = median([f["wall_ms"] for f in floor_runs])
        agg["floor_runs"] = [round(f["wall_ms"], 3) for f in floor_runs]
        if probe_runs:
            agg["probe"] = aggregate_probe(probe_runs)
        summary["instances"].append(agg)
        print(
            f"[run] {name}: release status={agg['statuses']} "
            f"conflicts={agg['conflicts_median']} wall_ms={agg['wall_ms_median']}",
            file=sys.stderr,
        )

    summary["par2_sum_s"] = round(sum(a["par2_s"] for a in summary["instances"]), 3)

    if args.minisat:
        summary["minisat"] = minisat_compare(paths, args.timeout_ms)
    else:
        summary["minisat"] = {"available": False, "error": "not requested (pass --minisat)"}

    (args.out_dir / "summary.json").write_text(
        json.dumps(summary, ensure_ascii=False, indent=2), encoding="utf-8"
    )
    table = render_table(summary)
    (args.out_dir / "table.md").write_text(table, encoding="utf-8")
    print(table)
    if args.json_stdout:
        print(json.dumps(summary, ensure_ascii=False))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
