///|
test "DRUP ends with the empty clause only when UNSAT" {
  let unsat = @src.parse_dimacs("p cnf 2 4\n1 2 0\n1 -2 0\n-1 2 0\n-1 -2 0\n")
  let lines : Array[String] = []
  let emit : (String) -> Unit raise = line => lines.push(line)
  let (result, stats) = @src.solve_with_drup(unsat, emit~)
  assert_true(result is @src.Unsat)
  // 预处理可能仅靠根层单元传播判定 UNSAT，此时不产生学习子句。
  assert_true(stats.conflicts >= 1)
  assert_true(lines.last() == Some("0\n"))
  lines.clear()
  let (result, _) = @src.solve_with_drup(unsat, emit~, budget=0)
  assert_true(result is @src.Unknown(_))
  assert_true(lines.is_empty())
  let sat = @src.parse_dimacs("p cnf 2 2\n1 2 0\n1 -2 0\n")
  let (result, _) = @src.solve_with_drup(sat, emit~)
  assert_true(result is @src.Sat(_))
  assert_true(!lines.contains("0\n"))
}

///|
test "nonchronological backtracking keeps the target layer assigned" {
  let clauses = @src.parse_dimacs("p cnf 3 2\n-1 -2 3 0\n-1 -2 -3 0\n")
  let (result, stats, proof) = @src.solve(clauses)
  assert_true(result is @src.Sat(model) && model[0] == @src.literal(1))
  assert_eq(stats.conflicts, 1)
  assert_eq(proof.length(), 1)
}

///|
test "backtracking preserves assignments propagated by learned root units" {
  let clauses = @src.parse_dimacs(
    "p cnf 6 6\n-1 2 0\n-1 -2 0\n1 3 0\n-3 4 0\n-5 6 0\n-5 -6 0\n",
  )
  let (result, stats, _) = @src.solve(clauses)
  assert_true(result is @src.Sat(model) && model[2] == @src.literal(3))
  assert_eq(stats.conflicts, 2)
}

///|
test "DRUP sink failure propagates to caller" {
  let unsat = @src.parse_dimacs("p cnf 1 2\n1 0\n-1 0\n")
  @test.assert_raise(() => {
    @src.solve_with_drup(unsat, emit=_ => raise Failure("sink failed"))
  })
}
