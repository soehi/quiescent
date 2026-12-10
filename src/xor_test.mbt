///|
/// XOR 编码方面的黑盒测试：只通过公开 API 构造完整 XOR 组的 CNF 编码，验证
/// 默认配置（`XOR_PROPAGATION_ENABLED = false`）下求解结果正确，且 SAT 模型
/// 逐子句成立。

///|
fn xb_clause(literals : Array[@src.Literal]) -> @src.Clause {
  @src.make_clause(literals)
}

///|
fn xb_model_satisfies(
  clauses : Array[@src.Clause],
  model : Array[@src.Literal],
) -> Bool {
  let assignment = Array::make(model.length() + 1, -1)
  for lit in model {
    if lit.variable >= 1 && lit.variable <= model.length() {
      assignment[lit.variable] = if lit.negated { 0 } else { 1 }
    }
  }
  for item in clauses {
    let mut satisfied = false
    for lit in item.literals {
      let value = assignment[lit.variable]
      if (lit.negated && value == 0) || (!lit.negated && value == 1) {
        satisfied = true
        break
      }
    }
    if !satisfied {
      return false
    }
  }
  true
}

///|
test "xor encoded sat instance yields a satisfying model" {
  // x1 ⊕ x2 ⊕ x3 = 1：覆盖所有偶校验赋值 (x1∨x2∨x3)、(x1∨¬x2∨¬x3)、
  // (¬x1∨x2∨¬x3)、(¬x1∨¬x2∨x3)。
  let clauses = [
    xb_clause([@src.literal(1), @src.literal(2), @src.literal(3)]),
    xb_clause([
      @src.literal(1),
      @src.literal(2, negated=true),
      @src.literal(3, negated=true),
    ]),
    xb_clause([
      @src.literal(1, negated=true),
      @src.literal(2),
      @src.literal(3, negated=true),
    ]),
    xb_clause([
      @src.literal(1, negated=true),
      @src.literal(2, negated=true),
      @src.literal(3),
    ]),
  ]
  let (result, _, _) = @src.solve(clauses)
  match result {
    @src.Sat(model) =>
      assert_true(
        xb_model_satisfies(clauses, model),
        msg="SAT 模型必须满足每个 XOR 编码子句",
      )
    _ => fail("expected SAT")
  }
}

///|
test "contradictory xor encodings are unsat" {
  // 同时要求 x1 ⊕ x2 = 1 与 x1 ⊕ x2 = 0，冲突。
  let clauses = [
    xb_clause([@src.literal(1), @src.literal(2)]),
    xb_clause([@src.literal(1, negated=true), @src.literal(2, negated=true)]),
    xb_clause([@src.literal(1), @src.literal(2, negated=true)]),
    xb_clause([@src.literal(1, negated=true), @src.literal(2)]),
  ]
  let (result, _, _) = @src.solve(clauses)
  assert_true(result is @src.Unsat)
}
