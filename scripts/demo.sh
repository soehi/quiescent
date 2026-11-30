#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

run_capture() {
  "$BIN" "$@" 2>&1 || true
}

expect_text() {
  local expected="$1"
  shift
  local out
  out="$("$BIN" "$@" 2>&1 || true)"
  printf '%s\n' "$out"
  if ! grep -q -- "$expected" <<<"$out"; then
    printf 'missing %s in output of: %s\n' "$expected" "$*" >&2
    exit 1
  fi
}

printf '%s\n' '=== build ==='
moon build --target native
BIN="$ROOT/_build/native/debug/build/cmd/main/main.exe"
if [[ ! -f "$BIN" ]]; then BIN="$ROOT/_build/native/debug/build/cmd/main/main"; fi

printf '%s\n' '=== help ==='
run_capture --help

printf '%s\n' '=== SAT (expected exit 10) ==='
expect_text "SAT" solve examples/formula_sat.cnf

printf '%s\n' '=== UNSAT (expected exit 20) ==='
expect_text "UNSAT" solve examples/formula.cnf

printf '%s\n' '=== UNKNOWN (expected exit 1) ==='
expect_text "UNKNOWN" solve --budget 0 examples/search.cnf

printf '%s\n' '=== solved sudoku ==='
expect_text "5 3 4" sudoku examples/solved.sudoku

printf '%s\n' '=== unsat sudoku (expected exit 20) ==='
expect_text "UNSAT" sudoku examples/unsat.sudoku

printf '%s\n' '=== 8 queens ==='
Queens="$(tr -d '[:space:]' < examples/queens.txt)"
expect_text "stats" queens "$Queens"

printf '%s\n' '=== encode sudoku ==='
"$BIN" encode sudoku examples/solved.sudoku | head -n 3

printf '%s\n' '=== encode queens ==='
run_capture encode queens 4

printf '%s\n' '=== stdin ==='
"$BIN" solve --quiet - < examples/formula_sat.cnf || actual=$?
actual="${actual:-0}"
if [[ "$actual" -ne 10 ]]; then
  printf 'expected stdin SAT exit 10, got %s\n' "$actual" >&2
  exit 1
fi

printf '%s\n' '=== malformed input (expected exit 2) ==='
expect_text "error" solve examples/unsat.sudoku

printf '%s\n' 'Demo completed successfully.'
