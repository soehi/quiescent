#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

run_expect() {
  local expected="$1"
  shift
  local actual=0
  moon run --target native cmd/main -- "$@" || actual=$?
  if [[ "$actual" -ne "$expected" ]]; then
    printf 'expected exit %s, got %s: %s\n' "$expected" "$actual" "$*" >&2
    exit 1
  fi
}

printf '%s\n' '=== build ==='
moon build --target native

printf '%s\n' '=== help ==='
run_expect 0 --help

printf '%s\n' '=== SAT (expected exit 10) ==='
run_expect 10 solve --proof examples/formula_sat.cnf

printf '%s\n' '=== UNSAT (expected exit 20) ==='
run_expect 20 solve --proof examples/formula.cnf

printf '%s\n' '=== UNKNOWN (expected exit 1) ==='
run_expect 1 solve --budget 0 examples/formula.cnf

printf '%s\n' '=== solved sudoku ==='
run_expect 10 sudoku examples/solved.sudoku

printf '%s\n' '=== unsat sudoku (expected exit 20) ==='
run_expect 20 sudoku examples/unsat.sudoku

printf '%s\n' '=== 8 queens ==='
Queens="$(tr -d '[:space:]' < examples/queens.txt)"
run_expect 10 queens "$Queens"

printf '%s\n' '=== encode sudoku ==='
moon run --target native cmd/main -- encode sudoku examples/solved.sudoku | head -n 3

printf '%s\n' '=== encode queens ==='
run_expect 0 encode queens 4

printf '%s\n' '=== stdin ==='
moon run --target native cmd/main -- solve --quiet - < examples/formula_sat.cnf || actual=$?
actual="${actual:-0}"
if [[ "$actual" -ne 10 ]]; then
  printf 'expected stdin SAT exit 10, got %s\n' "$actual" >&2
  exit 1
fi

printf '%s\n' '=== malformed input (expected exit 2) ==='
run_expect 2 solve examples/unsat.sudoku

printf '%s\n' 'Demo completed successfully.'
