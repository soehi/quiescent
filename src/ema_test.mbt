///|
/// 确定性 EMA 活动度契约测试：默认 VSIDS 与 EMA 结论一致、模型可复核、
/// 同输入统计可复现、非法 alpha 被拒绝，以及 `Solver::set_ema_alpha` 路径。

///|
fn ema_php3_2() -> Array[@src.Clause] {
  [
    clause([@src.literal(1), @src.literal(2)]),
    clause([@src.literal(3), @src.literal(4)]),
    clause([@src.literal(5), @src.literal(6)]),
    clause([@src.literal(1, negated=true), @src.literal(3, negated=true)]),
    clause([@src.literal(1, negated=true), @src.literal(5, negated=true)]),
    clause([@src.literal(3, negated=true), @src.literal(5, negated=true)]),
    clause([@src.literal(2, negated=true), @src.literal(4, negated=true)]),
    clause([@src.literal(2, negated=true), @src.literal(6, negated=true)]),
    clause([@src.literal(4, negated=true), @src.literal(6, negated=true)]),
  ]
}

///|
fn ema_sat_formula() -> Array[@src.Clause] {
  [
    clause([@src.literal(1), @src.literal(2)]),
    clause([@src.literal(1, negated=true), @src.literal(3)]),
    clause([@src.literal(2, negated=true), @src.literal(3)]),
  ]
}

///|
test "default VSIDS and EMA agree on fixed SAT and UNSAT formulas" {
  let sat_clauses = ema_sat_formula()
  let (default_sat, _, _) = @src.solve(sat_clauses)
  let (ema_sat, _, _) = @src.solve(sat_clauses, ema_alpha=0.5)
  assert_true(default_sat is @src.Sat(_))
  match ema_sat {
    @src.Sat(model) => {
      assert_model(sat_clauses, model)
      assert_true(@src.satisfies(sat_clauses, model))
    }
    _ => fail("EMA 求解应返回 SAT")
  }
  let unsat_clauses = ema_php3_2()
  let (default_unsat, _, _) = @src.solve(unsat_clauses)
  let (ema_unsat, _, _) = @src.solve(unsat_clauses, ema_alpha=0.5)
  assert_true(default_unsat is @src.Unsat)
  assert_true(ema_unsat is @src.Unsat)
}

///|
test "ema alpha zero matches default statistics field by field" {
  let clauses = ema_php3_2()
  let (default_result, default_stats, _) = @src.solve(clauses)
  let (explicit_result, explicit_stats, _) = @src.solve(clauses, ema_alpha=0.0)
  assert_eq(default_result, explicit_result)
  assert_eq(default_stats, explicit_stats)
}

///|
test "ema statistics are reproducible for identical inputs" {
  let clauses = ema_php3_2()
  let (first_result, first_stats, _) = @src.solve(clauses, ema_alpha=0.25)
  let (second_result, second_stats, _) = @src.solve(clauses, ema_alpha=0.25)
  assert_eq(first_result, second_result)
  assert_eq(first_stats, second_stats)
}

///|
test "ema alpha above one raises ParseError" {
  let message = try {
    let _ = @src.solve([], ema_alpha=1.1)
    "<no error>"
  } catch {
    @src.ParseError(message) => message
    error => "<unexpected error: \{error}>"
  }
  assert_true(message.contains("ema_alpha"))
}

///|
test "negative ema alpha raises ParseError" {
  let message = try {
    let _ = @src.solve([], ema_alpha=-0.25)
    "<no error>"
  } catch {
    @src.ParseError(message) => message
    error => "<unexpected error: \{error}>"
  }
  assert_true(message.contains("ema_alpha"))
}

///|
test "Solver::set_ema_alpha enables EMA for incremental solving" {
  let solver = @src.new_solver()
  solver.set_ema_alpha(0.25) catch {
    error => fail("set_ema_alpha 不应失败：\{error}")
  }
  let clauses = ema_sat_formula()
  for clause in clauses {
    solver.add_clause(clause) catch {
      error => fail("add_clause 不应失败：\{error}")
    }
  }
  let (result, _, _) = solver.solve() catch {
    error => fail("solve 不应失败：\{error}")
  }
  match result {
    @src.Sat(model) => {
      assert_model(clauses, model)
      assert_true(@src.satisfies(clauses, model))
    }
    _ => fail("set_ema_alpha 后应返回 SAT")
  }
}

///|
test "Solver::set_ema_alpha rejects invalid values" {
  let solver = @src.new_solver()
  let message = try {
    solver.set_ema_alpha(1.5)
    "<no error>"
  } catch {
    @src.ParseError(message) => message
    error => "<unexpected error: \{error}>"
  }
  assert_true(message.contains("ema_alpha"))
  let negative_message = try {
    solver.set_ema_alpha(-1.0)
    "<no error>"
  } catch {
    @src.ParseError(message) => message
    error => "<unexpected error: \{error}>"
  }
  assert_true(negative_message.contains("ema_alpha"))
}
