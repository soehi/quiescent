#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
gcc -O3 -march=native -std=c11 -Wall -Wextra mdp_solver.c -o mdp_solver.exe
echo "built mdp_solver.exe"
