#!/usr/bin/env bash
# Create a clean MoonBit consumer, install quiescent from mooncakes, and run
# one SAT and one UNSAT check. Intended to finish in under ten minutes.
set -euo pipefail

VERSION="${QUIESCENT_VERSION:-0.4.0}"
if [[ -n "${QUIESCENT_CONSUMER_DIR:-}" ]]; then
  BASE="$QUIESCENT_CONSUMER_DIR"
  CREATED_TEMP=0
else
  BASE="$(mktemp -d "${TMPDIR:-/tmp}/quiescent-consumer.XXXXXX")"
  CREATED_TEMP=1
fi
WORKDIR="$BASE/project"
KEEP="${QUIESCENT_KEEP_CONSUMER:-0}"

cleanup() {
  if [[ "$KEEP" != "1" && "$CREATED_TEMP" == "1" ]]; then
    rm -rf "$BASE"
  fi
}
trap cleanup EXIT

mkdir -p "$BASE"

start=$SECONDS

# The MoonBit CLI is a native program; convert the POSIX temp path on Windows.
if command -v cygpath >/dev/null 2>&1; then
  WORKDIR_FOR_MOON="$(cygpath -w "$WORKDIR")"
else
  WORKDIR_FOR_MOON="$WORKDIR"
fi

moon new "$WORKDIR_FOR_MOON" --user local --name consumer >/dev/null
cd "$WORKDIR"
moon add "soehi/quiescent@${VERSION}" >/dev/null

cat > cmd/main/moon.pkg <<'EOF'
import {
  "soehi/quiescent/src",
}

pkgtype(kind: "executable")
EOF

cat > cmd/main/main.mbt <<'EOF'
///|
fn main raise {
  let sat = @src.parse_dimacs("p cnf 1 1\n1 0\n")
  let (r1, _s1) = @src.solve_without_proof(sat)
  match r1 {
    @src.Sat(model) => {
      if !@src.satisfies(sat, model) {
        raise Failure("model check failed")
      }
      println("SAT: \{model.length()} assignments")
    }
    @src.Unsat => raise Failure("expected SAT")
    @src.Unknown(reason) => raise Failure("unexpected UNKNOWN: \{reason}")
  }
  let unsat = @src.parse_dimacs("p cnf 1 2\n1 0\n-1 0\n")
  let (r2, s2) = @src.solve_without_proof(unsat)
  match r2 {
    @src.Sat(_) => raise Failure("expected UNSAT")
    @src.Unsat => println("UNSAT after \{s2.conflicts} conflicts")
    @src.Unknown(reason) => raise Failure("unexpected UNKNOWN: \{reason}")
  }
}
EOF

moon build --target native >/dev/null
output="$(moon run cmd/main --target native 2>&1)"
printf '%s\n' "$output"
grep -q 'SAT: 1 assignments' <<<"$output"
grep -q 'UNSAT after 1 conflicts' <<<"$output"

elapsed=$((SECONDS - start))
echo "elapsed_s=$elapsed"
if (( elapsed >= 600 )); then
  echo "quickstart exceeded 10 minutes" >&2
  exit 1
fi
