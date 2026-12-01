///|
test "solver model satisfies the input clauses" {
  let clauses = @src.parse_dimacs("p cnf 3 3\n1 2 0\n-1 3 0\n-2 -3 0\n")
  let (result, _, _) = @src.solve(clauses) catch {
    @src.ParseError(message) => fail("solve failed: \{message}")
    _ => fail("solve failed")
  }
  let model = match result {
    @src.Sat(model) => model
    _ => fail("expected SAT")
  }
  assert_true(@src.satisfies(clauses, model))
}

///|
test "satisfies rejects wrong, partial and inconsistent models" {
  let clauses = [
    @src.make_clause([@src.literal(1), @src.literal(2)]),
    @src.make_clause([@src.literal(1, negated=true)]),
  ]
  // x1=false, x2=true 满足两个子句。
  assert_true(
    @src.satisfies(clauses, [@src.literal(1, negated=true), @src.literal(2)]),
  )
  // x1=true 违反第二个子句。
  assert_false(@src.satisfies(clauses, [@src.literal(1), @src.literal(2)]))
  // 缺少 x2 的取值，第一个子句无法判定为真。
  assert_false(@src.satisfies(clauses, [@src.literal(1, negated=true)]))
  // 同一变量互相矛盾的取值。
  assert_false(
    @src.satisfies(clauses, [
      @src.literal(1),
      @src.literal(1, negated=true),
      @src.literal(2),
    ]),
  )
  // 非正变量编号。
  assert_false(@src.satisfies(clauses, [@src.literal(0)]))
}
