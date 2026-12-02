///|
test "warm state reuses a learnt root assignment and saved polarity" {
  let solver = @src.Solver::new()
  // 默认先选 1，前两条子句冲突并学习 -1；剩余变量仍需搜索。
  let clauses = @src.parse_dimacs("p cnf 3 3\n-1 2 0\n-1 -2 0\n1 2 3 0\n")
  for clause in clauses {
    solver.add_clause(clause)
  }
  let (first, cold, _) = solver.solve()
  assert_true(first is @src.Sat(_))
  assert_true(cold.conflicts > 0)
  assert_true(solver.learnt_clause_count() > 0)
  let (second, warm, _) = solver.solve(budget=0)
  assert_eq(second, first)
  assert_eq(warm.conflicts, 0)
  assert_true(warm.peak_learnt_clauses > 0)
  solver.add_literals([@src.literal(1)])
  let (unsat, _, core) = solver.solve()
  assert_true(unsat is @src.Unsat)
  assert_true(core.is_empty())
  assert_true(solver.is_known_unsat())
}

///|
test "zero persistent limit can discard a learnt root reason before append" {
  let solver = @src.Solver::new(max_learnts=0)
  solver.add_literals([@src.literal(1, negated=true), @src.literal(2)])
  solver.add_literals([
    @src.literal(1, negated=true),
    @src.literal(2, negated=true),
  ])
  let (first, stats, _) = solver.solve()
  assert_true(first is @src.Sat(_))
  assert_true(stats.peak_learnt_clauses > 0)
  // 目标为 0 时仍保留根层赋值的原因子句。
  assert_true(solver.learnt_clause_count() <= 1)
  solver.clear_learnts()
  assert_eq(solver.learnt_clause_count(), 0)
  solver.add_literals([@src.literal(1), @src.literal(3)])
  let neg_3 = @src.literal(3, negated=true)
  let (assumed, _, _, core) = solver.solve_with_proof(assumptions=[neg_3])
  assert_true(assumed is @src.Unsat)
  assert_eq(core, [neg_3])
  assert_false(solver.is_known_unsat())
  let (unrestricted, _, _) = solver.solve()
  assert_true(unrestricted is @src.Sat(_))
  solver.add_literals([neg_3])
  let (unsat, _, _) = solver.solve()
  assert_true(unsat is @src.Unsat)
}

///|
test "expired and conflict budget returns do not leak assumptions" {
  let solver = @src.Solver::new()
  let independent = @src.Solver::new()
  let x = @src.literal(1)
  let nx = @src.literal(1, negated=true)
  let y = @src.literal(2)
  let ny = @src.literal(2, negated=true)
  for clause in [[x, y], [x, ny]] {
    solver.add_literals(clause)
    independent.add_literals(clause)
  }
  let (unknown, _, _) = solver.solve(assumptions=[nx], budget=0)
  assert_true(unknown is @src.Unknown(_))
  let (timed, _, _) = solver.solve(
    assumptions=[nx],
    deadline=Some(@src.make_deadline(milliseconds=0)),
  )
  assert_true(timed is @src.Unknown(_))
  assert_false(solver.is_known_unsat())
  let (base, _, _) = solver.solve()
  let (independent_base, _, _) = independent.solve()
  assert_true(base is @src.Sat(_))
  assert_true(independent_base is @src.Sat(_))
  assert_eq(independent.solve_calls(), 1)
}

///|
test "temporary high assumption indexes do not extend later models" {
  let solver = @src.Solver::new()
  solver.add_literals([@src.literal(1)])
  for max_var in [19, 1, 9, 1, 19] {
    let assumption = @src.literal(max_var)
    let (result, _, _) = solver.solve(assumptions=[assumption])
    guard result is @src.Sat(model) else { fail("expected SAT") }
    assert_eq(model.length(), max_var)
    assert_eq(model[max_var - 1], assumption)
  }
  solver.add_literals([@src.literal(21)])
  let (result, _, _) = solver.solve()
  guard result is @src.Sat(model) else { fail("expected SAT") }
  assert_eq(model.length(), 21)
  assert_eq(model[20], @src.literal(21))
}

///|
test "bounded solve restores eliminated and tautology-only variables" {
  let clauses = @src.parse_dimacs("p cnf 5 4\n1 2 0\n-1 3 0\n-3 4 0\n5 -5 0\n")
  let (result, stats) = @src.solve_without_proof(
    clauses,
    bounded_preprocess=true,
  )
  guard result is @src.Sat(model) else { fail("expected SAT") }
  assert_eq(model.length(), 5)
  assert_true(@src.satisfies(clauses, model))
  assert_true(stats.eliminated_variables > 0)
  assert_true(stats.preprocessed_clauses > 0)
  assert_true(stats.preprocessed_literals > 0)
}

///|
test "bounded solve still respects zero conflict budget" {
  let clauses = @src.parse_dimacs("p cnf 2 4\n1 2 0\n1 -2 0\n-1 2 0\n-1 -2 0\n")
  let (result, stats) = @src.solve_without_proof(
    clauses,
    budget=0,
    bounded_preprocess=true,
  )
  assert_true(result is @src.Unknown(_))
  assert_eq(stats.eliminated_variables, 0)
  let (unsat, _) = @src.solve_without_proof(clauses, bounded_preprocess=true)
  assert_true(unsat is @src.Unsat)
}
