///|
/// Minimal wasm-gc executable used as the release artifact.  It exercises the
/// library's DIMACS parser, solver and model checker without native stdio.
fn main {
  let (result, _) = try {
    let clauses = @src.parse_dimacs("p cnf 1 1\n1 0\n")
    @src.solve_without_proof(clauses)
  } catch {
    _ => abort("wasm smoke: parse or solve failed")
  }
  match result {
    @src.Sat(model) => {
      let clauses = try {
        @src.parse_dimacs("p cnf 1 1\n1 0\n")
      } catch {
        _ => abort("wasm smoke: reparse failed")
      }
      if !@src.satisfies(clauses, model) {
        abort("wasm smoke: model check failed")
      }
    }
    @src.Unsat => abort("wasm smoke: expected SAT")
    @src.Unknown(reason) => abort("wasm smoke: unexpected UNKNOWN \{reason}")
  }
}
