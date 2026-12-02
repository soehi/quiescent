///|
/// 错误与失败分类契约：库层 ParseError、Unknown 与 SAT 出口。
/// 这些用例不访问网络、不测量墙钟、不读取外部缓存。

///|
test "solve rejects a negative budget with ParseError" {
  let clauses = @src.parse_dimacs("p cnf 1 1\n1 0\n")
  let message = try {
    let _ = @src.solve(clauses, budget=-1)
    "<no error>"
  } catch {
    @src.ParseError(message) => message
    error => "<unexpected error: \{error}>"
  }
  assert_true(message.contains("budget"))
}

///|
test "solve rejects a learnt clause with ParseError" {
  let clauses = [@src.make_learnt_clause([@src.literal(1)])]
  let message = try {
    let _ = @src.solve(clauses)
    "<no error>"
  } catch {
    @src.ParseError(message) => message
    error => "<unexpected error: \{error}>"
  }
  assert_true(message.contains("learnt"))
}

///|
test "empty formula is SAT rather than an error" {
  let clauses = @src.parse_dimacs("p cnf 0 0\n")
  let (result, stats, proof) = @src.solve(clauses)
  assert_true(result is @src.Sat(model) && model.is_empty())
  assert_eq(stats.conflicts, 0)
  assert_true(proof.is_empty())
}

///|
test "malformed DIMACS raises ParseError with a location" {
  let message = try {
    let _ = @src.parse_dimacs("p cnf 1 1\nx 0\n")
    "<no error>"
  } catch {
    @src.ParseError(message) => message
    error => "<unexpected error: \{error}>"
  }
  assert_true(message.contains("line 2"))
  assert_true(message.contains("invalid literal 'x'"))
}

///|
test "make_deadline rejects negative milliseconds with ParseError" {
  let message = try {
    let _ = @src.make_deadline(milliseconds=-1)
    "<no error>"
  } catch {
    @src.ParseError(message) => message
    error => "<unexpected error: \{error}>"
  }
  assert_true(message.contains("墙钟截止时间"))
}

///|
test "exhausted budget yields Unknown instead of an exception" {
  // PHP(3,2)：根层无单元传播，首个决策层冲突即耗尽 budget=0。
  let clauses = @src.parse_dimacs(
    "p cnf 6 9\n" +
    "1 2 0\n3 4 0\n5 6 0\n" +
    "-1 -3 0\n-1 -5 0\n-3 -5 0\n" +
    "-2 -4 0\n-2 -6 0\n-4 -6 0\n",
  )
  let (result, stats, _) = @src.solve(clauses, budget=0)
  assert_true(
    result is @src.Unknown(reason) &&
    reason.contains("冲突预算 0 已耗尽"),
  )
  assert_true(stats.conflicts >= 1)
}
