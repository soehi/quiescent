#!/usr/bin/env python3
"""Independently verify a SAT model against a DIMACS CNF.

Usage: verify_model.py <cnf> <solver-output.txt>
Output: "VERIFIED clauses=N unsatisfied=0" or "FAILED ..."
"""
import sys


def parse_cnf(path):
    clauses = []
    nvars = 0
    with open(path, encoding="utf-8", errors="replace") as f:
        for line in f:
            line = line.strip()
            if not line or line[0] in "c%":
                continue
            if line.startswith("p"):
                nvars = int(line.split()[2])
                continue
            lits = [int(x) for x in line.split()]
            cur = []
            for lit in lits:
                if lit == 0:
                    clauses.append(cur)
                    cur = []
                else:
                    cur.append(lit)
    return nvars, clauses


def parse_model(path, nvars):
    assign = [0] * (nvars + 1)
    with open(path, encoding="utf-8", errors="replace") as f:
        for line in f:
            line = line.strip()
            if line.startswith("v"):
                for tok in line[1:].split():
                    lit = int(tok)
                    assign[abs(lit)] = 1 if lit > 0 else -1
            elif line == "SAT":
                continue
    return assign


def main():
    if len(sys.argv) != 3:
        print("usage: verify_model.py <cnf> <solver-output>")
        return 2
    nvars, clauses = parse_cnf(sys.argv[1])
    assign = parse_model(sys.argv[2], nvars)
    bad = 0
    for c in clauses:
        if not any((assign[abs(l)] > 0) == (l > 0) for l in c):
            bad += 1
    if bad:
        print(f"FAILED clauses={len(clauses)} unsatisfied={bad}")
        return 1
    print(f"VERIFIED clauses={len(clauses)} unsatisfied=0 vars={nvars}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
