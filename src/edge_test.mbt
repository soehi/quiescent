///|
/// 边界与畸形输入测试：任何输入都必须得到确定结果或带位置的诊断错误，
/// 不允许 panic 或数组越界。

///|
test "DIMACS empty formula parses and solves" {
  let clauses = @src.parse_dimacs("p cnf 0 0\n")
  assert_eq(clauses.length(), 0)
  let (result, _, _) = @src.solve(clauses)
  assert_true(result is @src.Sat(model) && model.length() == 0)
}

///|
test "only an empty clause is UNSAT" {
  let clauses = @src.parse_dimacs("p cnf 1 1\n0\n")
  assert_eq(clauses.length(), 1)
  assert_eq(clauses[0].literals.length(), 0)
  let (result, _, _) = @src.solve(clauses)
  assert_true(result is @src.Unsat)
}

///|
test "duplicate literals are deduplicated" {
  let clauses = @src.parse_dimacs("p cnf 2 1\n1 1 2 2 0\n")
  assert_eq(clauses[0].literals.length(), 4)
  let (result, _, _) = @src.solve(clauses)
  assert_true(result is @src.Sat(model) && model.length() == 2)
}

///|
test "tautological clauses are discarded" {
  let clauses = @src.parse_dimacs("p cnf 2 2\n1 -1 0\n2 0\n")
  assert_eq(clauses.length(), 2)
  let (result, _, _) = @src.solve(clauses)
  assert_true(result is @src.Sat(model) && model[1] == @src.literal(2))
}

///|
test "variable zero and negative variables raise" {
  @test.assert_raise(() => @src.solve([@src.make_clause([@src.literal(0)])]))
  @test.assert_raise(() => @src.solve([@src.make_clause([@src.literal(-1)])]))
  @test.assert_raise(() => @src.parse_dimacs("p cnf 1 1\n999999999999 0\n"))
}

///|
test "clause longer than one thousand literals" {
  let lits : Array[@src.Literal] = []
  let units : Array[@src.Clause] = []
  let mut v : Int32 = 1
  while v <= 1_500 {
    lits.push(@src.literal(v))
    units.push(@src.make_clause([@src.literal(v, negated=true)]))
    v += 1
  }
  let input : Array[@src.Clause] = [@src.make_clause(lits)]
  for unit in units {
    input.push(unit)
  }
  let (result, _, _) = @src.solve(input)
  assert_true(result is @src.Unsat)

  let sat_input = [@src.make_clause(lits)]
  let (sat_result, _, _) = @src.solve(sat_input)
  assert_true(sat_result is @src.Sat(model) && model.length() == 1_500)
}

///|
test "declared variable count smaller than actual is tolerated" {
  let clauses = @src.parse_dimacs("p cnf 1 1\n1 2 0\n")
  let (result, _, _) = @src.solve(clauses)
  assert_true(result is @src.Sat(model) && model.length() == 2)
}

///|
test "trailing comments after clauses" {
  let clauses = @src.parse_dimacs("p cnf 2 1\n1 2 0\nc trailing comment\n")
  assert_eq(clauses.length(), 1)
  let (result, _, _) = @src.solve(clauses)
  assert_true(result is @src.Sat(_))
}

///|
test "CRLF line endings" {
  let clauses = @src.parse_dimacs("c header\r\np cnf 2 1\r\n1 -2 0\r\n")
  assert_eq(clauses.length(), 1)
  assert_eq(
    clauses[0],
    @src.make_clause([@src.literal(1), @src.literal(2, negated=true)]),
  )
  let (result, _, _) = @src.solve(clauses)
  assert_true(result is @src.Sat(_))
}

///|
test "UTF-8 BOM yields a diagnostic error" {
  @test.assert_raise(() => @src.parse_dimacs("\u{FEFF}p cnf 1 1\n1 0\n"))
}

///|
test "truncated DIMACS yields diagnostic errors" {
  @test.assert_raise(() => @src.parse_dimacs("p cnf 2 1\n1 -2"))
  @test.assert_raise(() => @src.parse_dimacs("p cnf"))
  @test.assert_raise(() => @src.parse_dimacs("p cnf 2"))
  @test.assert_raise(() => @src.parse_dimacs("p cnf 2 1\n1 --2 0\n"))
}

///|
test "negative zero is an empty clause" {
  let clauses = @src.parse_dimacs("p cnf 1 1\n-0\n")
  assert_eq(clauses.length(), 1)
  assert_eq(clauses[0].literals.length(), 0)
  let (result, _, _) = @src.solve(clauses)
  assert_true(result is @src.Unsat)
}

///|
test "assumption on absent variable and empty clause interaction" {
  let clauses = @src.parse_dimacs("p cnf 1 1\n0\n")
  let (result, _, _, core) = @src.solve_with_assumptions(clauses, [
    @src.literal(5),
  ])
  assert_true(result is @src.Unsat)
  assert_eq(core.length(), 0)
}
