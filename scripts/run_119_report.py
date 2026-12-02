#!/usr/bin/env python3
"""Run the fixed 119-instance public benchmark against an isolated release worktree."""
from __future__ import annotations

import argparse
import hashlib
import importlib.util
import json
import math
import os
import re
import shlex
import shutil
import subprocess
import sys
import tempfile
from collections import Counter
from datetime import datetime, timezone
from pathlib import Path
from statistics import median
from time import perf_counter

SCRIPT = Path(__file__).resolve()
ROOT = SCRIPT.parent.parent
PINNED_MANIFEST = SCRIPT.with_name("sat_competition_manifest.json")
# Use LF for the pin so Git's Windows checkout conversion does not change it.
MANIFEST_LF_SHA256 = "331ed0687d04856b4d884b59cd8767332f499966497ebd1c960352856cf15d93"
TAG = "v0.9.0-rc1"
VERSION = "0.9.0-rc1"
COUNT = 119
SOLVED = {"sat", "unsat"}
STATUSES = SOLVED | {"unknown", "timeout", "error"}
BUILD = ["moon", "build", "--target", "native", "--release"]


def load_sibling(name):
    # -I excludes the script directory. Load just the trusted sibling by path.
    spec = importlib.util.spec_from_file_location(name, SCRIPT.with_name(f"{name}.py"))
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def check(condition, message):
    if not condition:
        raise ValueError(message)


def command_text(argv):
    if os.name == "nt":
        return "& " + " ".join("'" + str(arg).replace("'", "''") + "'" for arg in argv)
    return shlex.join([str(arg) for arg in argv])


def checked_output(argv, cwd, timeout=30):
    completed = subprocess.run(
        argv, cwd=cwd, capture_output=True, encoding="utf-8", errors="replace", timeout=timeout
    )
    check(completed.returncode == 0,
          f"exit={completed.returncode}: {command_text(argv)}: {completed.stderr.strip()}")
    return completed.stdout.strip()


def git(directory, *args):
    return checked_output(["git", "--no-optional-locks", "-C", str(directory), *args], ROOT)


def source_commit(source):
    check(source != ROOT and source == Path(git(source, "rev-parse", "--show-toplevel")).resolve(),
          f"--source must be a separate Git worktree root: {source}")
    tagged = git(ROOT, "rev-parse", "--verify", f"refs/tags/{TAG}^{{commit}}")
    head = git(source, "rev-parse", "--verify", "HEAD^{commit}")
    check(head == tagged, f"{source}: HEAD {head} does not match {TAG} ({tagged})")
    dirty = git(source, "status", "--porcelain=v1", "--untracked-files=all", "--ignore-submodules=none")
    check(not dirty, f"source worktree is dirty: {source}\n{dirty}")
    return head


def release_binary(source, bench):
    cli = source / "_build/native/release/build/cmd/main" / ("main.exe" if os.name == "nt" else "main")
    check(cli.is_file() and cli.resolve().is_relative_to(source),
          f"native release CLI missing from source worktree: {cli}; run {' '.join(BUILD)} there")
    cli = cli.resolve()
    digest = bench.sha256_file(cli)
    output = checked_output([str(cli), "--version"], source)
    check(re.fullmatch(r"(?:quiescent (?:version )?)?" + re.escape(VERSION), output),
          f"unexpected --version output from {cli}: {output!r}; expected {VERSION}")
    return cli, digest, output


def pinned_entries(cache, fetch, bench, parser):
    raw = PINNED_MANIFEST.read_bytes()
    check(hashlib.sha256(raw.replace(b"\r\n", b"\n")).hexdigest() == MANIFEST_LF_SHA256,
          f"fixed manifest SHA-256 mismatch: {PINNED_MANIFEST}")
    manifest = json.loads(raw)
    check(manifest["instance_count"] == len(manifest["instances"]) == COUNT,
          f"fixed manifest must contain {COUNT} instances")
    check(fetch.cache_is_outside_repo(cache) and cache.is_dir(),
          f"cache must be an existing directory outside the repository: {cache}")
    seen = {key: set() for key in ("gbd_id", "name", "sha256", "path")}
    paths = set()
    report_entries = []
    for entry in manifest["instances"]:
        name, identity, digest = (entry[key] for key in ("name", "gbd_id", "sha256"))
        relative = fetch.entry_path(entry)
        check(re.fullmatch(r"[0-9a-f]{32}", identity) and re.fullmatch(r"[0-9a-f]{64}", digest)
              and Path(name).name == name and relative == f"{identity}/{name}"
              and type(entry["bytes"]) is int and entry["bytes"] > 0,
              f"invalid manifest identity/path/digest/size: {identity} {name}")
        for key, values in seen.items():
            check(entry[key] not in values, f"duplicate manifest {key}: {entry[key]}")
            values.add(entry[key])
        check(entry["track"] in manifest["tracks"] and str(entry["year"]) == entry["track"].rsplit("_", 1)[-1],
              f"invalid track/year: {identity} {name}")
        cached = (cache / relative).resolve(strict=True)
        check(cached.is_relative_to(cache) and cached.is_file() and cached not in paths,
              f"cache path escapes the cache, is not a file, or aliases another entry: {cached}")
        paths.add(cached)
        absolute = {**entry, "path": str(cached)}
        measured = bench.entry_from_manifest(absolute, cache, parser)
        check(measured["size"] == entry["bytes"] and measured["sha256_matches"] is True,
              f"cache size/SHA-256 mismatch: {identity} {cached} "
              f"(expected {entry['bytes']} bytes {digest}, got {measured['size']} bytes {measured['sha256']})")
        report_entries.append({**measured, "gbd_id": identity})
    check({entry["track"] for entry in report_entries} == set(manifest["tracks"]),
          "fixed manifest does not cover every declared track")
    absolute_manifest = {
        **manifest,
        "source": manifest["dataset"],
        "instances": [{**entry, "path": row["path"]}
                      for entry, row in zip(manifest["instances"], report_entries, strict=True)],
    }
    return absolute_manifest, report_entries, hashlib.sha256(raw).hexdigest()


def minisat_probe():
    argv = [sys.executable, "-I", "-B", "-c",
            "import pysat; from pysat.solvers import Minisat22; "
            "solver = Minisat22(); solver.delete(); print(pysat.__version__)"]
    try:
        return {"status": "available", "version": checked_output(argv, ROOT)}
    except (OSError, ValueError, subprocess.TimeoutExpired) as error:
        return {"status": "unavailable", "detail": str(error)}


class SolverProcesses:
    """Capture the bytes behind bench_public's normalized process results."""

    TimeoutExpired = subprocess.TimeoutExpired

    def __init__(self):
        self.attempts = []

    def run(self, argv, *, capture_output, text, encoding, errors, timeout):
        attempt = {"argv": argv, "process_timeout_s": timeout, "returncode": None,
                   "stdout": b"", "stderr": b""}
        self.attempts.append(attempt)
        try:
            result = subprocess.run(argv, capture_output=capture_output, timeout=timeout)
        except subprocess.TimeoutExpired as error:
            attempt.update(stdout=error.stdout or b"", stderr=error.stderr or b"", watchdog=True)
            raise
        attempt.update(stdout=result.stdout, stderr=result.stderr, returncode=result.returncode)
        if text:
            result.stdout = result.stdout.decode(encoding, errors).replace("\r\n", "\n").replace("\r", "\n")
            result.stderr = result.stderr.decode(encoding, errors).replace("\r\n", "\n").replace("\r", "\n")
        return result

    def sample(self, solver, tier, repetition, runner, *args):
        started = perf_counter()
        try:
            result = runner(*args)
        except OSError as error:
            result = {"status": "error", "wall_ms": (perf_counter() - started) * 1000, "detail": str(error)}
        attempt = self.attempts[-1]
        if solver == "quiescent" and result["status"] in SOLVED | {"unknown"}:
            verdict = json.loads(attempt["stdout"].decode("utf-8", "replace")).get("result")
            verdict = verdict.lower() if isinstance(verdict, str) else None
            if verdict != result["status"]:
                attempt.update(exit_verdict=result["status"], json_verdict=verdict)
                result.update(status="error", detail=f"CLI JSON result {verdict!r} disagrees with exit status")
        attempt.update(solver=solver, timeout_s=tier, repetition=repetition, status=result["status"])
        return result


def measure(bench, entries, cli, budget, tiers, repetitions, mini_available):
    processes = SolverProcesses()
    bench.subprocess = processes
    instances, disagreements = [], []
    for index, entry in enumerate(entries, 1):
        processes.attempts.clear()
        cnf = Path(entry["resolved_path"])
        results = []
        for tier in tiers:
            runs = [processes.sample("quiescent", tier, repeat, bench.run_quiescent, cli, cnf, budget, tier)
                    for repeat in range(1, repetitions + 1)]
            result = bench.summarize_tier(runs, tier)
            result["samples"] = runs
            mini_runs = ([processes.sample("MiniSat22", tier, repeat, bench.run_minisat, cnf, tier)
                          for repeat in range(1, repetitions + 1)] if mini_available else [])
            mini = bench.summarize_minisat(mini_runs, tier * 1000) if mini_runs else {"status": "unavailable"}
            mini.update(samples=mini_runs, peak_rss_kb=None)
            if repetitions == 1:
                result["deterministic"] = mini["deterministic"] = None
            result["minisat"] = mini
            results.append(result)
        # Compare every definitive result for this identity, including repeats and tiers.
        verdicts = {attempt.get(key) for attempt in processes.attempts
                    for key in ("status", "exit_verdict", "json_verdict")} & SOLVED
        if verdicts == SOLVED:
            disagreements.append((entry, list(processes.attempts)))
            print(f"VERDICT DISAGREEMENT {entry['gbd_id']} {entry['name']}", file=sys.stderr, flush=True)
        instances.append({**entry, "results": results})
        if index % 10 == 0 or index == COUNT:
            print(f"Measured {index}/{COUNT} instances", flush=True)
    return instances, disagreements


def validate_results(manifest, report, cli_digest, source, commit, cache, bench, fetch):
    instances, config = report["instances"], report["config"]
    check(len(instances) == len(manifest["instances"]) == COUNT, "result instance count mismatch")
    tiers, repetitions = config["timeouts_s"], config["repetitions"]
    mini_available = report["minisat"]["status"] == "available"
    tracks = Counter(entry["track"] for entry in manifest["instances"])
    for expected, actual in zip(manifest["instances"], instances, strict=True):
        identity = expected["gbd_id"]
        for key in ("gbd_id", "name", "path", "track", "expected", "sha256"):
            check(actual[key] == expected[key], f"result {key} mismatch for {identity}")
        check(actual["year"] == str(expected["year"]) and actual["resolved_path"] == expected["path"]
              and actual["size"] == expected["bytes"] and actual["manifest_sha256"] == expected["sha256"]
              and actual["sha256_matches"] is True, f"result metadata mismatch for {identity}")
        check([row["timeout_s"] for row in actual["results"]] == tiers, f"missing/reordered tiers for {identity}")
        for row in actual["results"]:
            label = f"{identity} at {row['timeout_s']:g}s"
            check(row["status"] in STATUSES and len(row["samples"]) == row["runs"] == repetitions
                  and all(sample["status"] in STATUSES for sample in row["samples"]),
                  f"missing or invalid quiescent samples for {label}")
            mini = row["minisat"]
            mini_statuses = STATUSES | {"unavailable"}
            check(mini["status"] in mini_statuses and len(mini["samples"]) == (repetitions if mini_available else 0)
                  and all(sample["status"] in mini_statuses for sample in mini["samples"]),
                  f"missing or invalid MiniSat22 samples for {label}")
        # The cache is shared. Refuse publication if a benchmark input changed during the run.
        path = Path(expected["path"])
        check(path.resolve(strict=True) == path and path.is_relative_to(cache) and path.is_file(),
              f"cache path changed during run: {path}")
        problem = fetch.verify_cached(expected, path)
        check(not problem, f"cache changed during run: {path}: {problem}")
    for tier in tiers:
        key = f"{tier:g}"
        summary = report["summary"]
        check(summary["by_timeout"][key]["instances"] == COUNT
              and set(summary["by_track"]) == set(tracks)
              and all(summary["by_track"][track]["by_timeout"][key]["instances"] == count
                      for track, count in tracks.items()), f"summary coverage mismatch at {key}s")
    check(source_commit(source) == commit, f"source commit changed during run: {source}")
    check(bench.sha256_file(Path(config["cli"])) == cli_digest, "native release CLI changed during run")
    check(bench.sha256_file(PINNED_MANIFEST) == report["provenance"]["manifest_sha256"],
          "fixed manifest changed during run")


def atomic_write(path, text):
    path.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(mode="w", encoding="utf-8", newline="\n", dir=path.parent,
                                     prefix=f".{path.name}.", delete=False) as handle:
        temporary = Path(handle.name)
        try:
            handle.write(text)
            handle.close()
            os.replace(temporary, path)
        finally:
            temporary.unlink(missing_ok=True)


def write_json(path, data):
    atomic_write(path, json.dumps(data, indent=2, ensure_ascii=False, allow_nan=False) + "\n")


def save_disagreements(directory, disagreements):
    records = []
    for instance, attempts in disagreements:
        identity = instance["gbd_id"]
        records.append({"gbd_id": identity, "name": instance["name"], "attempts": []})
        for index, attempt in enumerate(attempts, 1):
            record = {key: value for key, value in attempt.items() if key not in ("stdout", "stderr")}
            for stream in ("stdout", "stderr"):
                path = directory / f"{identity}-{index}.{stream}"
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_bytes(attempt[stream])
                record[stream] = str(path)
            records[-1]["attempts"].append(record)
    return records


def coverage_lines(report, bench):
    config = report["config"]
    lines = ["## 覆盖与判定比例", "",
             "| timeout 档 | 清单覆盖 | quiescent solved | MiniSat22 solved | MiniSat22 UNKNOWN | MiniSat22 超时 | MiniSat22 错误 | MiniSat22 unavailable | 双方均判定且一致 |",
             "| --- | --- | --- | --- | ---: | ---: | ---: | ---: | ---: |"]
    for index, tier in enumerate(config["timeouts_s"]):
        results = [row["results"][index] for row in report["instances"]]
        stats = report["summary"]["by_timeout"][f"{tier:g}"]
        mini = bench.mini_stats_for_tier(report["instances"], index, config["repetitions"])
        both = sum(row["status"] in SOLVED and row["minisat"]["status"] in SOLVED for row in results)
        agreed = sum(row["status"] in SOLVED and row["status"] == row["minisat"]["status"] for row in results)
        q_ratio = f"{stats['solved']}/{COUNT}（{stats['solved'] / COUNT:.1%}）"
        mini_solved = mini["sat"] + mini["unsat"]
        mini_ratio = ("unavailable" if mini["unavailable"] == COUNT else
                      f"{mini_solved}/{COUNT}（{mini_solved / COUNT:.1%}）")
        lines.append(f"| {tier:g}s | {len(results)}/{COUNT} | {q_ratio} | {mini_ratio} | "
                     f"{mini['unknown']} | {mini['timeout']} | {mini['error']} | {mini['unavailable']} | {agreed}/{both} |")
    lines.append("")
    return lines


def display_ms(value):
    return "—" if value is None else f"{value:.1f}"


def portable_reproduction(config):
    worktree = "_build/graph-evidence/PERF-08/rc1"
    runner = ["python", "-I", "-B", "scripts/run_119_report.py", "--source", worktree,
              "--budget", str(config["budget"]), "--repetitions", str(config["repetitions"])]
    for tier in config["timeouts_s"]:
        runner.extend(("--timeout", repr(tier)))
    if os.name == "nt":
        build = [f"Push-Location {worktree}", " ".join(BUILD), "Pop-Location"]
    else:
        build = [f"(cd {worktree} && {' '.join(BUILD)})"]
    return " ".join(runner), [f"git worktree add --detach {worktree} {TAG}", *build,
                              "python -I -B scripts/fetch_industrial.py --verify-only"]


def markdown_report(report, bench):
    config, provenance = report["config"], report["provenance"]
    mini = report["minisat"]
    runner, preparation = portable_reproduction(config)
    versions = []
    for line in report["toolchain"]["moon"].splitlines():
        version = re.match(r"^((?:moon|moonc|moonrun)\s+\S+(?:\s+\([^)]*\))?)", line.strip())
        if version:
            versions.append(version[1])
    cli_path = "_build/native/release/build/cmd/main/" + ("main.exe" if os.name == "nt" else "main")
    repeat_note = ("单次运行未检验确定性。" if config["repetitions"] == 1 else
                   "统计一致性按同一档位的重复运行比较。")
    note = "\n".join([
        "",
        f"- 候选标签与提交：`{TAG}` / `{provenance['commit']}`",
        f"- CLI `--version`：`{provenance['cli_version']}`；CLI SHA-256：`{provenance['cli_sha256']}`",
        f"- 固定清单 SHA-256：`{provenance['manifest_sha256']}`",
        "- 运行目录保留 `manifest.json`（绝对路径清单）、`raw-results.json` 与 `run-evidence.json`。",
        f"- MiniSat22：{mini['status']}" + (f"（python-sat `{mini['version']}`）" if "version" in mini else ""),
        f"- {repeat_note}",
    ])
    rendered = bench.markdown({
        **report,
        "config": {**config, "command": runner},
        "toolchain": {**report["toolchain"], "moon": " / ".join(versions) or "见运行证据", "cli": cli_path},
        "environment": {**report["environment"], "note": note},
    })
    timing = (
        "- quiescent 传入 `--budget` 和 `--timeout-ms`。墙钟从父进程启动 CLI 前计至子进程完成，"
        "包含 DIMACS 解析和 JSON 输出。RSS 取 CLI 输出的进程峰值。进程 watchdog 为档位加 5 秒，"
        "触发时墙钟按名义档位记录。\n"
        "- MiniSat22 使用同机独立 Python 子进程，未设置冲突预算。Python 按 token 解析 DIMACS，"
        "解析单独计时，并容许跨行子句和缺末尾 `0` 的子句。`solve_limited` 以同档位定时中断，"
        "求解墙钟含启动定时器的开销，排除解析和 solver 初始化。进程 watchdog 为档位加 10 秒，"
        "进程超时或错误时记录的墙钟可为父进程经过时间。MiniSat22 未采集 RSS。\n"
        "- 每档 SAT/UNSAT 计入墙钟，任一重复为 UNKNOWN、超时或错误时计 `2 × timeout`。"
        "MiniSat22 unavailable 行不计 PAR-2。缺失的实测字段用 `—` 或 `-` 表示，"
        "总冲突只累加已报告值。MiniSat22 worker 在读取统计失败时对已判定行沿用工具的零值回退。"
    )
    old_timing = ("- quiescent 的墙钟与 RSS 包含进程启动、DIMACS 解析与 JSON 输出；"
                  "MiniSat22 的墙钟只包含 `solve_limited`，解析单独记录。两者不是内核速度比。")
    check(old_timing in rendered, "bench_public Markdown methodology changed")
    rendered = rendered.replace(old_timing, timing, 1).replace(
        "本文件由 `scripts/bench_public.py` 生成。",
        "本文件由 `scripts/run_119_report.py` 调用 `scripts/bench_public.py` 生成。", 1)
    lines = []
    ordered = sorted(report["instances"], key=lambda row: row["track"])
    row_details = iter((instance["name"], row["minisat"]) for instance in ordered for row in instance["results"])
    table = None
    for line in rendered.splitlines():
        if line == "## 汇总":
            lines.extend(coverage_lines(report, bench))
        if line.startswith("| "):
            cells = line[2:-2].split(" | ")
            if cells[-1] == "已判定统计一致":
                table = "summary"
            elif cells[-2:] == ["确定", "MiniSat22"]:
                table = "instances"
            if table == "summary" and config["repetitions"] == 1:
                cells.pop()
            elif table == "instances":
                if config["repetitions"] == 1:
                    cells.pop(-2)
                if cells[0] == "实例":
                    cells.extend(("MiniSat22 冲突", "MiniSat22 墙钟 ms", "MiniSat22 解析 ms"))
                elif cells[0] == "---":
                    cells.extend(("---:", "---:", "---:"))
                else:
                    name, detail = next(row_details, (None, None))
                    check(cells[0] == name, f"bench_public Markdown row order mismatch: {cells[0]}")
                    conflicts = detail.get("conflicts")
                    walls = [sample["wall_ms"] for sample in detail["samples"] if sample.get("wall_ms") is not None]
                    parses = [sample["parse_ms"] for sample in detail["samples"] if sample.get("parse_ms") is not None]
                    cells.append(str(conflicts) if conflicts is not None else "—")
                    cells.extend((display_ms(median(walls) if walls else None), display_ms(median(parses) if parses else None)))
                line = "| " + " | ".join(cells) + " |"
            if table == "summary":
                line = "| " + " | ".join(cells) + " |"
        else:
            table = None
        lines.append(line)
    check(next(row_details, None) is None, "bench_public Markdown dropped rows")
    fence = "powershell" if os.name == "nt" else "sh"
    code = "\n".join([f"```{fence}", *preparation, runner, "```"])
    return "\n".join(lines).replace(f"```powershell\n{runner}\n```", code, 1) + "\n"


def run(args, parser):
    bench = load_sibling("bench_public")
    fetch = load_sibling("fetch_industrial")
    source, cache = args.source.resolve(strict=True), (args.cache or fetch.default_cache()).resolve()
    directory, markdown = args.output_dir.resolve(), args.markdown.resolve()
    outputs = {name: directory / filename for name, filename in (
        ("manifest", "manifest.json"), ("json", "raw-results.json"), ("evidence", "run-evidence.json"),
        ("disagreements", "disagreements.json"),
    )}
    derived = [*outputs.values(), directory / "disagreement-output", markdown]
    protected = {SCRIPT, PINNED_MANIFEST, SCRIPT.with_name("bench_public.py"), SCRIPT.with_name("fetch_industrial.py")}
    check(len(set(derived)) == len(derived) and all(path.resolve() == path and path not in protected
          and not path.is_relative_to(cache) and not path.is_relative_to(source)
          for path in derived), "output paths alias each other or overlap benchmark inputs")
    commit = source_commit(source)
    manifest, entries, manifest_digest = pinned_entries(cache, fetch, bench, parser)
    cli, cli_digest, cli_version = release_binary(source, bench)
    moon = shutil.which("moon")
    check(moon, "moon is required on PATH to record the build toolchain")
    moon_version = checked_output([moon, "version", "--all"], source)
    check(moon_version, "moon version --all returned empty output")
    machine = bench.machine_info()
    minisat = minisat_probe()
    tiers = sorted(set(args.timeout))
    argv = [sys.executable, "-I", "-B", str(SCRIPT), "--source", str(source), "--cache", str(cache),
            "--output-dir", str(directory), "--markdown", str(markdown), "--budget", str(args.budget),
            "--repetitions", str(args.repetitions)]
    for tier in tiers:
        argv.extend(("--timeout", repr(tier)))
    config = {"manifest": str(outputs["manifest"]), "instances": [], "track": [], "year": [], "limit": None,
              "budget": args.budget, "timeouts_s": tiers, "repetitions": args.repetitions,
              "skip_minisat": False, "cli": str(cli), "json": str(outputs["json"]),
              "markdown": str(markdown), "command": command_text(argv), "argv": argv}
    provenance = {"tag": TAG, "commit": commit, "source": str(source), "cache": str(cache),
                  "cli_sha256": cli_digest, "cli_version": cli_version,
                  "pinned_manifest": str(PINNED_MANIFEST), "manifest_sha256": manifest_digest,
                  "manifest_lf_sha256": MANIFEST_LF_SHA256, "evidence": str(outputs["evidence"]),
                  "build": {"cwd": str(source), "argv": BUILD, "moon_executable": moon,
                            "toolchain_origin": "moon version --all in the build environment supplied by the operator"}}
    toolchain = {"moon": moon_version, "components": {line.split()[0]: line for line in moon_version.splitlines() if line.split()},
                 "python": machine["python"], "cli": str(cli)}
    environment = {"title": "SAT Competition 工业基准（119 个固定实例）",
                   "source": manifest["source"], "date": datetime.now(timezone.utc).astimezone().isoformat(timespec="seconds")}
    metadata = {"machine": machine, "config": config, "provenance": provenance,
                "toolchain": toolchain, "environment": environment, "minisat": minisat}
    evidence = {"schema_version": 1, **metadata, "status": "running", "verified_inputs": COUNT}
    write_json(outputs["manifest"], manifest)
    evidence["absolute_manifest_sha256"] = bench.sha256_file(outputs["manifest"])
    write_json(outputs["evidence"], evidence)
    print(f"Verified {COUNT}/{COUNT} inputs; {TAG} {commit}; MiniSat22 {minisat['status']}", flush=True)
    try:
        instances, disagreements = measure(bench, entries, cli, args.budget, tiers, args.repetitions,
                                           minisat["status"] == "available")
        summary = bench.build_summary(instances, tiers, args.repetitions)
        if args.repetitions == 1:
            summaries = [summary, *summary["by_timeout"].values()]
            for track in summary["by_track"].values():
                summaries.extend([track, *track["by_timeout"].values()])
            for item in summaries:
                item["deterministic"] = None
        report = {"schema_version": bench.SCHEMA_VERSION, **metadata, "instances": instances, "summary": summary}
        write_json(outputs["json"], report)
        evidence["raw_results_sha256"] = bench.sha256_file(outputs["json"])
        records = save_disagreements(directory / "disagreement-output", disagreements)
        write_json(outputs["disagreements"], records)
        evidence.update(disagreements=len(records), disagreement_index=str(outputs["disagreements"]))
        if records:
            evidence.update(status="verdict_disagreement", exit_code=1)
            write_json(outputs["evidence"], evidence)
            print(f"VERDICT DISAGREEMENT: {len(records)} instance(s); evidence: {outputs['disagreements']}",
                  file=sys.stderr)
            return 1
        validate_results(manifest, report, cli_digest, source, commit, cache, bench, fetch)
        text = markdown_report(report, bench)
        evidence.update(status="validated", exit_code=0, coverage=f"{COUNT}/{COUNT}",
                        markdown_sha256=hashlib.sha256(text.encode("utf-8")).hexdigest())
        write_json(outputs["evidence"], evidence)
        atomic_write(markdown, text)
    except (OSError, ValueError, subprocess.SubprocessError) as error:
        evidence.update(status="failed", exit_code=2, error=str(error))
        write_json(outputs["evidence"], evidence)
        raise
    print(f"Published {COUNT}/{COUNT}: {markdown}", flush=True)
    return 0


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source", required=True, type=Path, help=f"clean isolated worktree at {TAG}")
    parser.add_argument("--budget", type=int, default=100000)
    parser.add_argument("--timeout", type=float, action="append", default=None, help="timeout in seconds (repeatable, default 5)")
    parser.add_argument("--repetitions", type=int, default=1)
    parser.add_argument("--cache", type=Path, help="override the cache location used by fetch_industrial.py")
    parser.add_argument("--output-dir", type=Path, default=ROOT / "_build/graph-evidence/PERF-08/run")
    parser.add_argument("--markdown", type=Path, default=ROOT / "docs/PUBLIC-BENCHMARKS-INDUSTRIAL-119.md")
    args = parser.parse_args()
    args.timeout = args.timeout or [5.0]
    if args.budget < 0 or args.repetitions < 1:
        parser.error("--budget must be >= 0 and --repetitions must be >= 1")
    if any(not math.isfinite(tier) or tier < 0.001 or not math.isfinite(tier * 1000) for tier in args.timeout):
        parser.error("--timeout must be finite and at least 0.001 seconds")
    try:
        return run(args, parser)
    except (OSError, ValueError, subprocess.SubprocessError) as error:
        print(f"PERF-08 failed: {error}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main())
