#!/usr/bin/env python3
"""Static checks for the tag-triggered release workflow.

This script deliberately uses only the Python standard library. It does not
import PyYAML; the checks run against the workflow text with small indentation
aware helpers so that the script has no third-party dependency.

Usage:
    python -I -B scripts/check_release_workflow.py [WORKFLOW_PATH]

Defaults to ``.github/workflows/release.yml``. Prints ``OK`` or ``MISSING`` for
every required property and exits with status 1 if any check fails.
"""

from __future__ import annotations

import re
import sys
from pathlib import Path

DEFAULT_WORKFLOW = ".github/workflows/release.yml"

# The release workflow must reuse the commit pins already present in ci.yml.
EXPECTED_USES = {
    "actions/checkout": "11bd71901bbe5b1630ceea73d27597364c9af683",
    "hustcer/setup-moonbit": "618b32d610fecdbe9069cefcc01b7bcdb03ede29",
    "actions/upload-artifact": "65462800fd760344b1a7b4382951275a0abb4808",
}

PINNED_USES_RE = re.compile(r"^([^@\s]+)@([0-9a-fA-F]{40})$")
USES_LINE_RE = re.compile(r"^\s*(?:-\s*)?uses:\s*([^\s#]+)")

MOON_COMMANDS = (
    ("moon check --deny-warn", re.compile(r"moon\s+check\s+--deny-warn\b")),
    ("moon test --target native", re.compile(r"moon\s+test\s+--target\s+native\b")),
    (
        "moon build --target native --release",
        re.compile(r"moon\s+build\s+--target\s+native\s+--release\b"),
    ),
    (
        "moon build --target wasm-gc --release",
        re.compile(r"moon\s+build\s+--target\s+wasm-gc\s+--release\b"),
    ),
)


def indent_of(line: str) -> int:
    return len(line) - len(line.lstrip(" "))


def is_blank_or_comment(line: str) -> bool:
    stripped = line.strip()
    return not stripped or stripped.startswith("#")


def block_bounds(lines: list[str], start: int) -> tuple[int, int]:
    """Return [start + 1, end) for the indented block introduced by ``start``."""
    parent_indent = indent_of(lines[start])
    end = start + 1
    while end < len(lines):
        line = lines[end]
        if line.strip() and indent_of(line) <= parent_indent:
            break
        end += 1
    return start + 1, end


def find_key(
    lines: list[str],
    key: str,
    start: int = 0,
    end: int | None = None,
    min_indent: int = 0,
) -> tuple[int, int, str] | None:
    """Find ``key:`` (optionally after a list dash) at or below ``min_indent``."""
    stop = len(lines) if end is None else end
    pattern = re.compile(r"^(\s*)(?:-\s+)?" + re.escape(key) + r"\s*:(.*)$")
    for index in range(start, stop):
        match = pattern.match(lines[index])
        if not match:
            continue
        indent = len(match.group(1))
        if indent < min_indent:
            continue
        return index, indent, match.group(2).strip()
    return None


def find_step_containing(
    lines: list[str], needles: tuple[str, ...]
) -> tuple[int, int] | None:
    """Find a ``- name:`` step block that contains every needle."""
    step_re = re.compile(r"^(\s*)-\s+name:\s*(.*)$")
    for index, line in enumerate(lines):
        match = step_re.match(line)
        if not match:
            continue
        _, end = block_bounds(lines, index)
        block = "\n".join(lines[index:end])
        if all(needle in block for needle in needles):
            return index, end
    return None


def parse_tags(lines: list[str], index: int, value: str) -> list[str]:
    tags: list[str] = []
    if value:
        stripped = value.strip()
        if stripped.startswith("[") and stripped.endswith("]"):
            items = stripped[1:-1].split(",")
        else:
            items = [stripped]
        for item in items:
            token = item.strip().strip("\"'")
            if token:
                tags.append(token)
        return tags

    _, end = block_bounds(lines, index)
    item_re = re.compile(r"^\s*-\s*([^#]*?)\s*(?:#.*)?$")
    for line in lines[index + 1 : end]:
        match = item_re.match(line)
        if match:
            token = match.group(1).strip().strip("\"'")
            if token:
                tags.append(token)
    return tags


def check_trigger(lines: list[str]) -> tuple[bool, str]:
    on_index = find_key(lines, "on", min_indent=0)
    if on_index is None:
        return False, "workflow has no top-level on: block"
    index, indent, _ = on_index
    start, end = block_bounds(lines, index)
    push_index = find_key(lines, "push", start, end, min_indent=indent + 1)
    if push_index is None:
        return False, "on: block has no push trigger"
    push_idx, push_indent, _ = push_index
    push_start, push_end = block_bounds(lines, push_idx)
    tags_index = find_key(lines, "tags", push_start, push_end, min_indent=push_indent + 1)
    if tags_index is None:
        return False, "push trigger has no tags filter"
    tags_idx, _, tags_value = tags_index
    tags = parse_tags(lines, tags_idx, tags_value)
    if "v*" not in tags:
        return False, "push tags filter does not contain v* (found: %s)" % (tags or "none")
    return True, "push tags v*"


def check_permissions(lines: list[str]) -> tuple[bool, str]:
    perm_index = find_key(lines, "permissions", min_indent=0)
    if perm_index is None:
        return False, "workflow has no top-level permissions: block"
    index, indent, _ = perm_index
    start, end = block_bounds(lines, index)
    contents = find_key(lines, "contents", start, end, min_indent=indent + 1)
    if contents is None:
        return False, "permissions: block has no contents entry"
    _, _, value = contents
    value = value.split("#", 1)[0].strip().strip("\"'")
    if value != "read":
        return False, "permissions.contents is %r, expected 'read'" % value
    return True, "permissions contents: read"


def collect_uses(lines: list[str]) -> list[str]:
    uses: list[str] = []
    for line in lines:
        if line.lstrip().startswith("#"):
            continue
        match = USES_LINE_RE.match(line)
        if match:
            uses.append(match.group(1))
    return uses


def check_pinned_uses(lines: list[str]) -> tuple[bool, str]:
    uses = collect_uses(lines)
    if not uses:
        return False, "workflow has no uses: entries"
    bad: list[str] = []
    pinned: dict[str, set[str]] = {}
    for reference in uses:
        match = PINNED_USES_RE.match(reference)
        if not match:
            bad.append(reference)
            continue
        action, sha = match.group(1), match.group(2).lower()
        pinned.setdefault(action, set()).add(sha)
    if bad:
        return False, "unpinned uses: %s" % ", ".join(bad)
    for action, expected_sha in EXPECTED_USES.items():
        if expected_sha not in pinned.get(action, set()):
            actual = sorted(pinned.get(action, set())) or ["absent"]
            return False, "%s is not pinned to ci.yml SHA %s (found: %s)" % (
                action,
                expected_sha,
                ", ".join(actual),
            )
    return True, "all uses: pinned to 40-hex SHAs reused from ci.yml"


def check_version_step(lines: list[str]) -> tuple[bool, str]:
    block = find_step_containing(lines, ("GITHUB_REF_NAME", "moon.mod"))
    if block is None:
        return False, "no step references both GITHUB_REF_NAME and moon.mod"
    start, end = block
    text = "\n".join(lines[start:end])
    if not re.search(r"GITHUB_REF_NAME#v\b|\$\{GITHUB_REF_NAME#v\}", text):
        return False, "version step does not strip the v prefix from GITHUB_REF_NAME"
    return True, "tag/version step compares GITHUB_REF_NAME against moon.mod and strips v"


def check_moon_commands(text: str) -> tuple[bool, str]:
    missing = [name for name, pattern in MOON_COMMANDS if not pattern.search(text)]
    if missing:
        return False, "missing moon commands: %s" % ", ".join(missing)
    return True, "four moon commands present"


def check_sha256sums(text: str) -> tuple[bool, str]:
    if not re.search(r"sha256sum[^\n]*>\s*[\"']?SHA256SUMS[\"']?", text):
        return False, "no sha256sum command writes SHA256SUMS"
    return True, "SHA256SUMS generated with sha256sum"


def extract_upload_paths(lines: list[str], start: int, end: int) -> list[str]:
    path_index = find_key(lines, "path", start, end)
    if path_index is None:
        return []
    index, indent, value = path_index
    value = value.split("#", 1)[0].strip()
    if value and not value.startswith(("|", ">")):
        return [item.strip().strip("\"'") for item in value.split(",") if item.strip()]
    paths: list[str] = []
    _, path_end = block_bounds(lines, index)
    for line in lines[index + 1 : path_end]:
        stripped = line.strip()
        if not stripped or stripped.startswith("#"):
            continue
        paths.append(stripped.strip("\"'"))
    return paths


def check_artifact_paths(lines: list[str], text: str) -> tuple[bool, str]:
    if "actions/upload-artifact@" not in text:
        return False, "no actions/upload-artifact step"
    step_re = re.compile(r"^(\s*)-\s+name:\s*(.*)$")
    for index, line in enumerate(lines):
        if not step_re.match(line):
            continue
        _, end = block_bounds(lines, index)
        block_text = "\n".join(lines[index:end])
        if "actions/upload-artifact@" not in block_text:
            continue
        paths = extract_upload_paths(lines, index, end)
        if not paths:
            return False, "upload-artifact step has no path: entries"
        has_tarball = any(
            path.endswith(".tar.gz") and "quiescent-" in path for path in paths
        )
        has_sums = any(path.endswith("SHA256SUMS") for path in paths)
        naked = [
            path
            for path in paths
            if path.rstrip("/") in {"dist/quiescent", "dist/quiescent.wasm", "quiescent", "quiescent.wasm"}
            or path.endswith("/quiescent")
        ]
        missing = []
        if not has_tarball:
            missing.append("release tarball")
        if not has_sums:
            missing.append("SHA256SUMS")
        if naked:
            return False, "upload path still includes naked files: %s (found: %s)" % (
                ", ".join(naked),
                ", ".join(paths),
            )
        if missing:
            return False, "upload path misses %s (found: %s)" % (
                ", ".join(missing),
                ", ".join(paths),
            )
        return True, "upload path includes tarball and SHA256SUMS only"
    return False, "actions/upload-artifact is not used in a named step"


def check_native_smoke(text: str) -> tuple[bool, str]:
    missing = []
    if not re.search(r"dist/quiescent\s+--version\b", text):
        missing.append("--version smoke")
    if not re.search(r"dist/quiescent\s+solve\s+examples/formula\.cnf\b", text):
        missing.append("UNSAT solve smoke")
    if not re.search(r"-ne\s+20\b", text):
        missing.append("expected exit 20 check")
    if "set +e" not in text or "set -e" not in text:
        missing.append("explicit exit-code capture around solve")
    if missing:
        return False, "missing native smoke checks: %s" % ", ".join(missing)
    return True, "native --version exits 0 and solve expects UNSAT exit 20"


def check_tarball(text: str) -> tuple[bool, str]:
    if not re.search(r"chmod\s+755\s+dist/quiescent\b", text):
        return False, "native dist/quiescent is not chmod 755 before packaging"
    if "quiescent-${GITHUB_REF_NAME}.tar.gz" not in text:
        return False, "tarball name is not dist/quiescent-${GITHUB_REF_NAME}.tar.gz"
    tar_line = ""
    for line in text.splitlines():
        if re.search(r"\btar\s+-czf\b", line):
            tar_line = line
            break
    if not tar_line:
        return False, "no tar -czf packaging command"
    missing = []
    if not re.search(r"(?:^|\s)quiescent(?:\s|$)", tar_line):
        missing.append("native quiescent")
    if "quiescent.wasm" not in tar_line:
        missing.append("quiescent.wasm")
    if "SHA256SUMS" not in tar_line:
        missing.append("SHA256SUMS")
    if "-C dist" not in tar_line:
        missing.append("-C dist")
    if missing:
        return False, "tar -czf misses %s (found: %s)" % (
            ", ".join(missing),
            tar_line.strip(),
        )
    return True, "tarball packages native 755, wasm and SHA256SUMS"


def check_no_publish(text: str) -> tuple[bool, str]:
    forbidden = []
    if re.search(r"\bmoon\s+publish\b", text):
        forbidden.append("moon publish")
    if re.search(r"\bgh\s+release\s+create\b", text) or "action-gh-release" in text:
        forbidden.append("GitHub release creation")
    if forbidden:
        return False, "workflow must not run %s" % ", ".join(forbidden)
    return True, "no moon publish and no GitHub release creation"


def main(argv: list[str]) -> int:
    workflow_path = Path(argv[1]) if len(argv) > 1 else Path(DEFAULT_WORKFLOW)
    checks: list[tuple[str, bool, str]] = []

    if not workflow_path.is_file():
        checks.append(("workflow file exists", False, str(workflow_path)))
        report(checks)
        return 1

    text = workflow_path.read_text(encoding="utf-8")
    lines = text.splitlines()

    checks.append(("trigger is push tags v*",) + check_trigger(lines))
    checks.append(("permissions contents: read",) + check_permissions(lines))
    checks.append(("all uses: pinned to 40-hex SHAs",) + check_pinned_uses(lines))
    checks.append(("version step compares GITHUB_REF_NAME and moon.mod",) + check_version_step(lines))
    checks.append(("four required moon commands",) + check_moon_commands(text))
    checks.append(("SHA256SUMS generated",) + check_sha256sums(text))
    checks.append(("native smoke checks",) + check_native_smoke(text))
    checks.append(("tarball packaging",) + check_tarball(text))
    checks.append(("artifact upload paths",) + check_artifact_paths(lines, text))
    checks.append(("no publish or release creation",) + check_no_publish(text))

    report(checks)
    return 0 if all(ok for _, ok, _ in checks) else 1


def report(checks: list[tuple[str, bool, str]]) -> None:
    failed = 0
    for label, ok, detail in checks:
        status = "OK" if ok else "MISSING"
        suffix = "" if ok else " (%s)" % detail
        print("[%s] %s%s" % (status, label, suffix))
        if not ok:
            failed += 1
    print("summary: %d checks, %d missing" % (len(checks), failed))


if __name__ == "__main__":
    sys.exit(main(sys.argv))
