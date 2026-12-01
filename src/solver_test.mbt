///|
/// 黑盒 CDCL 求解器测试：只通过 src 的公开 API 构造输入和验证结果。

///|
fn clause(literals : Array[@src.Literal]) -> @src.Clause {
  @src.make_clause(literals)
}

///|
fn model_satisfies(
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
#warnings("-unused_value")
fn brute_force_sat(clauses : Array[@src.Clause], num_variables : Int32) -> Bool {
  for mask in 0..<(1 << num_variables) {
    let mut satisfied_all = true
    for item in clauses {
      let mut satisfied = false
      for lit in item.literals {
        let bit = (mask >> (lit.variable - 1)) & 1
        if (bit == 1 && !lit.negated) || (bit == 0 && lit.negated) {
          satisfied = true
          break
        }
      }
      if !satisfied {
        satisfied_all = false
        break
      }
    }
    if satisfied_all {
      return true
    }
  }
  false
}

///|
fn assert_model(
  clauses : Array[@src.Clause],
  model : Array[@src.Literal],
) -> Unit raise {
  assert_true(
    model_satisfies(clauses, model),
    msg="SAT 模型必须满足每个原始子句",
  )
}

///|
test "sat model satisfies every clause" {
  let clauses = [
    clause([@src.literal(1)]),
    clause([@src.literal(1), @src.literal(2)]),
    clause([@src.literal(1, negated=true), @src.literal(2)]),
  ]
  let (result, stats, proof) = @src.solve(clauses)
  match result {
    @src.Sat(model) => assert_model(clauses, model)
    _ => fail("expected SAT")
  }
  assert_eq(stats.decisions, 0)
  assert_true(proof.length() == 0)
}

///|
test "unsat two variable four clause formula" {
  let clauses = [
    clause([@src.literal(1)]),
    clause([@src.literal(1), @src.literal(2)]),
    clause([@src.literal(1, negated=true), @src.literal(2)]),
    clause([@src.literal(2, negated=true)]),
  ]
  let (result, _, proof) = @src.solve(clauses)
  assert_true(result is @src.Unsat)
  assert_true(proof[proof.length() - 1] is @src.Final)
}

///|
test "empty clause is unsat" {
  let (result, stats, proof) = @src.solve([clause([])])
  assert_true(result is @src.Unsat)
  assert_eq(stats.conflicts, 0)
  assert_true(proof[proof.length() - 1] is @src.Final)
}

///|
test "empty cnf is sat with empty model" {
  let (result, _, proof) = @src.solve([])
  assert_true(result is @src.Sat(model) && model.length() == 0)
  assert_true(proof.length() == 0)
}

///|
test "singleton clauses propagate without decisions" {
  let clauses = [
    clause([@src.literal(1)]),
    clause([@src.literal(2)]),
    clause([@src.literal(3)]),
  ]
  let (result, stats, proof) = @src.solve(clauses)
  match result {
    @src.Sat(model) => assert_model(clauses, model)
    _ => fail("expected SAT")
  }
  assert_eq(stats.decisions, 0)
  assert_true(proof.length() == 0)
}

///|
test "contradictory singletons are unsat" {
  let (result, _, proof) = @src.solve([
    clause([@src.literal(1)]),
    clause([@src.literal(1, negated=true)]),
  ])
  assert_true(result is @src.Unsat)
  assert_true(proof[proof.length() - 1] is @src.Final)
}

///|
test "root propagation detects unsat without search" {
  let clauses = [
    clause([@src.literal(1)]),
    clause([@src.literal(1), @src.literal(2)]),
    clause([@src.literal(1, negated=true), @src.literal(2)]),
    clause([@src.literal(2, negated=true)]),
  ]
  let (result, stats, _) = @src.solve(clauses, budget=100_000)
  assert_true(result is @src.Unsat, msg="UNSAT 四子句公式应返回 Unsat")
  assert_true(stats.conflicts >= 1)
}

///|
test "repeated solves are deterministic including proof" {
  let clauses = [
    clause([@src.literal(1), @src.literal(2)]),
    clause([@src.literal(2), @src.literal(3)]),
    clause([@src.literal(1, negated=true), @src.literal(3)]),
    clause([@src.literal(2, negated=true)]),
    clause([@src.literal(3, negated=true)]),
  ]
  let first = @src.solve(clauses)
  let second = @src.solve(clauses)
  assert_true(first.0 == second.0)
  assert_true(first.1 == second.1)
  assert_true(first.2 == second.2)
}

///|
test "learnt proof trace ends with final" {
  // (x∨y) ∧ (x∨¬y) ∧ (¬x∨z) ∧ (¬x∨¬z) 需要冲突分析。
  let clauses = [
    clause([@src.literal(1), @src.literal(2)]),
    clause([@src.literal(1), @src.literal(2, negated=true)]),
    clause([@src.literal(1, negated=true), @src.literal(3)]),
    clause([@src.literal(1, negated=true), @src.literal(3, negated=true)]),
  ]
  let (result, stats, proof) = @src.solve(clauses)
  assert_true(result is @src.Unsat)
  assert_true(stats.learnt_clauses > 0, msg="应至少学习一个子句")
  assert_true(proof[proof.length() - 1] is @src.Final)
}

///|
test "unknown budget is reported honestly" {
  let clauses = [
    clause([@src.literal(1), @src.literal(2)]),
    clause([@src.literal(1), @src.literal(2, negated=true)]),
    clause([@src.literal(1, negated=true), @src.literal(3)]),
    clause([@src.literal(1, negated=true), @src.literal(3, negated=true)]),
  ]
  let (result, _, _) = @src.solve(clauses, budget=0)
  assert_true(
    match result {
      Unknown(_) => true
      _ => false
    },
  )
}

///|
test "tautologies and duplicate literals are normalized" {
  let clauses = [
    clause([@src.literal(1), @src.literal(1, negated=true), @src.literal(1)]),
    clause([@src.literal(2), @src.literal(2)]),
  ]
  let (result, _, _) = @src.solve(clauses)
  match result {
    @src.Sat(model) => assert_model([clauses[1]], model)
    _ => fail("expected SAT")
  }
}

///|
test "invalid variable and negative budget raise" {
  @test.assert_raise(() => @src.solve([clause([@src.literal(0)])]))
  @test.assert_raise(() => @src.solve([], budget=-1))
}

///|
test "learnt input clauses are rejected" {
  @test.assert_raise(() => {
    @src.solve([@src.make_learnt_clause([@src.literal(1)])])
  })
}

///|
test "empty formula is satisfiable" {
  let (result, _, _) = @src.solve([])
  assert_true(result is @src.Sat(model) && model.length() == 0)
}

///|
fn core_is_unsat(
  clauses : Array[@src.Clause],
  core : Array[@src.Literal],
) -> Bool raise {
  let units : Array[@src.Clause] = []
  for lit in core {
    units.push(clause([lit]))
  }
  let combined : Array[@src.Clause] = []
  for item in clauses {
    combined.push(item)
  }
  for unit in units {
    combined.push(unit)
  }
  let (result, _, _) = @src.solve(combined)
  result is @src.Unsat
}

///|
test "assumptions restrict the returned model" {
  let clauses = [clause([@src.literal(1), @src.literal(2)])]
  let assumptions = [@src.literal(1, negated=true)]
  let (result, _, _, core) = @src.solve_with_assumptions(clauses, assumptions)
  match result {
    Sat(model) => {
      assert_true(model_satisfies(clauses, model))
      assert_true(core.length() == 0)
      let assignment = Array::make(model.length() + 1, -1)
      for lit in model {
        assignment[lit.variable] = if lit.negated { 0 } else { 1 }
      }
      for assumption in assumptions {
        let value = assignment[assumption.variable]
        assert_true(
          (assumption.negated && value == 0) ||
          (!assumption.negated && value == 1),
        )
      }
    }
    _ => fail("expected SAT under assumption")
  }
}

///|
test "unsat assumptions return a valid core subset" {
  let clauses = [clause([@src.literal(1), @src.literal(2)])]
  let assumptions = [
    @src.literal(1, negated=true),
    @src.literal(2, negated=true),
  ]
  let (result, _, _, core) = @src.solve_with_assumptions(clauses, assumptions)
  assert_true(result is @src.Unsat)
  assert_true(core.length() > 0)
  for lit in core {
    let mut found = false
    for assumption in assumptions {
      if assumption == lit {
        found = true
      }
    }
    assert_true(found)
  }
  assert_true(core_is_unsat(clauses, core) catch { _ => false })
}

///|
test "assumption conflicting with root unit is reported" {
  let clauses = [clause([@src.literal(1)])]
  let (result, _, _, core) = @src.solve_with_assumptions(clauses, [
    @src.literal(1, negated=true),
  ])
  assert_true(result is @src.Unsat)
  assert_eq(core, [@src.literal(1, negated=true)])
}

///|
test "unsat formula alone yields empty core" {
  let clauses = [
    clause([@src.literal(1)]),
    clause([@src.literal(1, negated=true)]),
  ]
  let (result, _, _, core) = @src.solve_with_assumptions(clauses, [
    @src.literal(2),
  ])
  assert_true(result is @src.Unsat)
  assert_eq(core.length(), 0)
}

///|
test "assumptions may mention variables absent from clauses" {
  let clauses = [clause([@src.literal(1), @src.literal(2)])]
  let (result, _, _, _) = @src.solve_with_assumptions(clauses, [@src.literal(3)])
  match result {
    Sat(model) => {
      assert_eq(model.length(), 3)
      assert_true(model_satisfies(clauses, model))
      assert_eq(model[2], @src.literal(3))
    }
    _ => fail("expected SAT with fresh assumption variable")
  }
}

///|
test "invalid assumption variables raise" {
  @test.assert_raise(() => @src.solve_with_assumptions([], [@src.literal(0)]))
  @test.assert_raise(() => @src.solve_with_assumptions([], [@src.literal(-3)]))
}
