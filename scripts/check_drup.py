"""Independently check a text DRUP certificate against a DIMACS CNF."""

import argparse
from collections import Counter
from pathlib import Path


def read_cnf(path):
    clauses = Counter()
    clause = set()
    header = False
    with path.open(encoding="utf-8-sig") as source:
        for line in source:
            fields = line.split()
            if not fields or fields[0] == "c":
                continue
            if not header:
                if len(fields) != 4 or fields[:2] != ["p", "cnf"]:
                    raise ValueError("expected DIMACS header")
                header = True
                continue
            for field in fields:
                if field.startswith("c"):
                    break
                lit = int(field)
                if lit == 0:
                    clauses[frozenset(clause)] += 1
                    clause.clear()
                else:
                    clause.add(lit)
    if not header or clause:
        raise ValueError("incomplete DIMACS input")
    return clauses


def unit_conflict(clauses, candidate):
    # Negate every literal in the candidate and look for a contradiction by
    # unit propagation. Sets keep duplicate literals from blocking propagation.
    true = {-lit for lit in candidate}
    false = set(candidate)
    if true & false:
        return True
    while True:
        changed = False
        for clause in clauses:
            if clause & true:
                continue
            remaining = clause - false
            if not remaining:
                return True
            if len(remaining) == 1:
                lit = next(iter(remaining))
                true.add(lit)
                false.add(-lit)
                changed = True
        if not changed:
            return False


def check(cnf, certificate):
    clauses = read_cnf(cnf)
    additions = deletions = 0
    finished = False
    with certificate.open(encoding="ascii") as proof:
        for number, line in enumerate(proof, 1):
            fields = line.split()
            if not fields:
                continue
            if finished:
                raise ValueError(f"proof line {number}: data after empty clause")
            deleting = fields[0] == "d"
            values = tuple(map(int, fields[1:] if deleting else fields))
            if not values or values[-1] != 0 or 0 in values[:-1]:
                raise ValueError(f"proof line {number}: expected one final 0")
            clause = frozenset(values[:-1])
            if deleting:
                if not clauses[clause]:
                    raise ValueError(f"proof line {number}: clause to delete is absent")
                clauses[clause] -= 1
                if clauses[clause] == 0:
                    del clauses[clause]
                deletions += 1
            else:
                if not unit_conflict(clauses, clause):
                    raise ValueError(f"proof line {number}: addition fails RUP")
                clauses[clause] += 1
                additions += 1
                finished = not clause
    if not finished:
        raise ValueError("certificate is missing the final empty clause")
    return additions, deletions


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("cnf", type=Path)
    parser.add_argument("proof", type=Path)
    args = parser.parse_args()
    try:
        additions, deletions = check(args.cnf, args.proof)
    except (OSError, ValueError) as error:
        parser.exit(1, f"INVALID: {error}\n")
    print(f"VERIFIED: {additions} additions, {deletions} deletions")


if __name__ == "__main__":
    main()
