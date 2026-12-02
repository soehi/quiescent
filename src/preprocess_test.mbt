///|
/// 黑盒预处理测试：只通过 src 的公开 API 构造输入和验证结果。

///|
fn pre_clause(literals : Array[@src.Literal]) -> @src.Clause {
  @src.make_clause(literals)
}

///|
fn pre_rand_next(state : @ref.Ref[Int32]) -> Int32 {
  let next = (state.val * 25173 + 13849) % 65536
  state.val = next
  next
}

///|
/// 固定 LC 参数的确定性 3-SAT 生成器，变量编号 1..variables。
fn pre_random_3sat(
  seed : Int32,
  variables : Int32,
  clause_count : Int32,
) -> Array[@src.Clause] {
  let state = @ref.Ref(seed)
  let clauses : Array[@src.Clause] = []
  for _ in 0..<clause_count {
    let a = pre_rand_next(state) % variables + 1
    let b = pre_rand_next(state) % variables + 1
    let c = pre_rand_next(state) % variables + 1
    let na = pre_rand_next(state) % 2 == 1
    let nb = pre_rand_next(state) % 2 == 1
    let nc = pre_rand_next(state) % 2 == 1
    clauses.push(
      pre_clause([
        @src.literal(a, negated=na),
        @src.literal(b, negated=nb),
        @src.literal(c, negated=nc),
      ]),
    )
  }
  clauses
}

///|
/// 用预处理赋值和化简后模型的取值补全 1..max_var 的完整模型；
/// 冲突时以后出现的取值为准（预处理赋值在模型之后覆盖）。
fn pre_extend_model(
  assignments : Array[@src.Literal],
  model : Array[@src.Literal],
  max_var : Int32,
) -> Array[@src.Literal] {
  let values : Array[Bool] = Array::make(max_var, false)
  for lit in model {
    if lit.variable >= 1 && lit.variable <= max_var {
      values[lit.variable - 1] = !lit.negated
    }
  }
  for lit in assignments {
    if lit.variable >= 1 && lit.variable <= max_var {
      values[lit.variable - 1] = !lit.negated
    }
  }
  let merged : Array[@src.Literal] = []
  for index in 0..<max_var {
    merged.push(@src.literal(index + 1, negated=!values[index]))
  }
  merged
}

///|
test "unit chain propagates to fixpoint" {
  let clauses = [
    pre_clause([@src.literal(1)]),
    pre_clause([@src.literal(1, negated=true), @src.literal(2)]),
    pre_clause([@src.literal(2, negated=true), @src.literal(3)]),
  ]
  let result = @src.preprocess(clauses) catch {
    @src.ParseError(message) => fail("preprocess failed: \{message}")
    _ => fail("preprocess failed")
  }
  assert_false(result.unsat)
  assert_eq(result.clauses.length(), 0)
  assert_eq(result.assignments.length(), 3)
  assert_true(result.assignments[0] == @src.literal(1))
  assert_true(result.assignments[1] == @src.literal(2))
  assert_true(result.assignments[2] == @src.literal(3))
  assert_eq(result.removed_clauses, 3)
  assert_eq(result.removed_literals, 5)
}

///|
test "opposite unit clauses are unsat" {
  let clauses = [
    pre_clause([@src.literal(1)]),
    pre_clause([@src.literal(1, negated=true)]),
  ]
  let result = @src.preprocess(clauses) catch {
    @src.ParseError(message) => fail("preprocess failed: \{message}")
    _ => fail("preprocess failed")
  }
  assert_true(result.unsat)
  assert_eq(result.clauses.length(), 0)
  assert_eq(result.removed_clauses, 2)
}

///|
test "satisfied clauses and falsified literals are counted" {
  let clauses = [
    pre_clause([@src.literal(1)]),
    pre_clause([@src.literal(1), @src.literal(2)]),
    pre_clause([@src.literal(1, negated=true), @src.literal(2), @src.literal(3)]),
  ]
  let result = @src.preprocess(clauses) catch {
    @src.ParseError(message) => fail("preprocess failed: \{message}")
    _ => fail("preprocess failed")
  }
  assert_false(result.unsat)
  assert_eq(result.assignments.length(), 1)
  assert_true(result.assignments[0] == @src.literal(1))
  // 单元子句与被满足子句删除，只剩 ¬x 被证伪后的 [y, z]。
  assert_eq(result.clauses.length(), 1)
  assert_eq(result.clauses[0].literals.length(), 2)
  assert_true(result.clauses[0].literals[0] == @src.literal(2))
  assert_true(result.clauses[0].literals[1] == @src.literal(3))
  assert_eq(result.removed_clauses, 2)
  assert_eq(result.removed_literals, 4)
}

///|
test "propagation conflict through a falsified unit is unsat" {
  let clauses = [
    pre_clause([@src.literal(1)]),
    pre_clause([@src.literal(1, negated=true), @src.literal(2)]),
    pre_clause([@src.literal(2, negated=true)]),
  ]
  let result = @src.preprocess(clauses) catch {
    @src.ParseError(message) => fail("preprocess failed: \{message}")
    _ => fail("preprocess failed")
  }
  assert_true(result.unsat)
  assert_eq(result.clauses.length(), 0)
  assert_eq(result.removed_clauses, 3)
  assert_eq(result.removed_literals, 4)
}

///|
test "empty clause input is unsat" {
  let clauses = [pre_clause([])]
  let result = @src.preprocess(clauses) catch {
    @src.ParseError(message) => fail("preprocess failed: \{message}")
    _ => fail("preprocess failed")
  }
  assert_true(result.unsat)
  assert_eq(result.clauses.length(), 0)
  assert_eq(result.assignments.length(), 0)
  assert_eq(result.removed_clauses, 1)
  assert_eq(result.removed_literals, 0)
}

///|
test "pure literals are disabled by default" {
  let clauses = [
    pre_clause([@src.literal(1), @src.literal(2)]),
    pre_clause([@src.literal(1, negated=true), @src.literal(2)]),
  ]
  let off = @src.preprocess(clauses) catch {
    @src.ParseError(message) => fail("preprocess failed: \{message}")
    _ => fail("preprocess failed")
  }
  assert_false(off.unsat)
  assert_eq(off.assignments.length(), 0)
  assert_eq(off.clauses.length(), 2)
  assert_eq(off.removed_clauses, 0)
  assert_eq(off.removed_literals, 0)
  let on = @src.preprocess(clauses, allow_pure_literal=true) catch {
    @src.ParseError(message) => fail("preprocess failed: \{message}")
    _ => fail("preprocess failed")
  }
  assert_false(on.unsat)
  // 变量 2 只以正极性出现，按编号升序贪心赋值。
  assert_eq(on.assignments.length(), 1)
  assert_true(on.assignments[0] == @src.literal(2))
  assert_eq(on.clauses.length(), 0)
  assert_eq(on.removed_clauses, 2)
  assert_eq(on.removed_literals, 4)
  assert_true(@src.satisfies(clauses, on.assignments))
}

///|
test "random 3-sat preprocessing preserves satisfiability" {
  for round in 0..<20 {
    let clauses = pre_random_3sat(round + 11, 8, 32)
    let pre = @src.preprocess(clauses) catch {
      @src.ParseError(message) => fail("preprocess failed: \{message}")
      _ => fail("preprocess failed")
    }
    let (original, _, _) = @src.solve(clauses) catch {
      @src.ParseError(message) => fail("solve failed: \{message}")
      _ => fail("solve failed")
    }
    let (reduced, _, _) = @src.solve(pre.clauses) catch {
      @src.ParseError(message) => fail("solve failed: \{message}")
      _ => fail("solve failed")
    }
    // 化简不得改变可满足性。
    match (original, reduced) {
      (@src.Sat(_), @src.Unsat) | (@src.Unsat, @src.Sat(_)) =>
        fail("preprocess changed satisfiability")
      _ => ()
    }
    if pre.unsat {
      assert_true(
        original is @src.Unsat,
        msg="preprocess UNSAT but original is not",
      )
    }
    match reduced {
      @src.Sat(model) => {
        let merged = pre_extend_model(pre.assignments, model, 8)
        assert_true(
          @src.satisfies(clauses, merged),
          msg="assignments 回填后的模型必须满足原公式",
        )
      }
      @src.Unsat => assert_true(original is @src.Unsat)
      @src.Unknown(message) => fail("solve unknown: \{message}")
    }
  }
}
