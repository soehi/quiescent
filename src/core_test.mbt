///|
fn contains_assumption(core : Array[@src.Literal], variable : Int32) -> Bool {
  for lit in core {
    if lit.variable == variable && lit.negated {
      return true
    }
  }
  false
}

///|
test "minimize_assumptions removes redundant assumptions" {
  // (x1 ∨ x2) ∧ (x1 ∨ x3)，假设 ¬x1、¬x2、¬x3；¬x3 不影响矛盾。
  let clauses = @src.parse_dimacs("p cnf 3 2\n1 2 0\n1 3 0\n")
  let core = [
    @src.literal(1, negated=true),
    @src.literal(2, negated=true),
    @src.literal(3, negated=true),
  ]
  let (minimal, stats) = @src.minimize_assumptions(clauses, core) catch {
    @src.ParseError(message) => fail("minimize failed: \{message}")
    _ => fail("minimize failed")
  }
  // 任意一个极小核心都必须包含 ¬x1，并再包含 ¬x2 或 ¬x3 之一。
  assert_eq(minimal.length(), 2)
  assert_true(contains_assumption(minimal, 1))
  assert_true(
    contains_assumption(minimal, 2) || contains_assumption(minimal, 3),
  )
  assert_true(stats.propagations >= 1)
}

///|
test "minimal core solve keeps UNSAT and SAT paths intact" {
  let unsat = @src.parse_dimacs("p cnf 3 2\n1 2 0\n1 3 0\n")
  let (result, _, _, core) = @src.solve_with_minimal_core(unsat, [
    @src.literal(1, negated=true),
    @src.literal(2, negated=true),
    @src.literal(3, negated=true),
  ]) catch {
    @src.ParseError(message) => fail("solve failed: \{message}")
    _ => fail("solve failed")
  }
  assert_true(result is @src.Unsat)
  assert_eq(core.length(), 2)
  assert_true(contains_assumption(core, 1))
  assert_true(contains_assumption(core, 2) || contains_assumption(core, 3))
  let sat = @src.parse_dimacs("p cnf 2 1\n1 2 0\n")
  let (result, _, _, core) = @src.solve_with_minimal_core(sat, [
    @src.literal(1, negated=true),
  ]) catch {
    _ => fail("solve failed")
  }
  assert_true(result is @src.Sat(_))
  assert_true(core.is_empty())
}
