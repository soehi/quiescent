///|
fn rand_next(state : @ref.Ref[Int32]) -> Int32 {
  let next = (state.val * 25173 + 13849) % 65536
  state.val = next
  next
}

///|
fn random_cnf(
  seed : Int32,
  variables : Int32,
  clause_count : Int32,
) -> Array[@src.Clause] {
  let state = @ref.Ref(seed)
  let clauses : Array[@src.Clause] = []
  for _ in 0..<clause_count {
    let a = rand_next(state) % variables + 1
    let b = rand_next(state) % variables + 1
    let c = rand_next(state) % variables + 1
    let na = rand_next(state) % 2 == 1
    let nb = rand_next(state) % 2 == 1
    let nc = rand_next(state) % 2 == 1
    clauses.push(
      @src.make_clause([
        @src.literal(a, negated=na),
        @src.literal(b, negated=nb),
        @src.literal(c, negated=nc),
      ]),
    )
  }
  clauses
}

///|
fn same_result(left : @src.SolveResult, right : @src.SolveResult) -> Bool {
  match (left, right) {
    (Sat(_), Sat(_)) => true
    (Unsat, Unsat) => true
    (Unknown(_), Unknown(_)) => true
    _ => false
  }
}

///|
test "incremental addition flips SAT to UNSAT" {
  let solver = @src.Solver::new()
  solver.add_literals([@src.literal(1)]) catch {
    @src.ParseError(message) => fail("add failed: \{message}")
    _ => fail("add failed")
  }
  let (first, _, _) = solver.solve() catch {
    @src.ParseError(message) => fail("solve failed: \{message}")
    _ => fail("solve failed")
  }
  assert_true(first is @src.Sat(_))
  assert_false(solver.is_known_unsat())
  solver.add_literals([@src.literal(1, negated=true)]) catch {
    @src.ParseError(message) => fail("add failed: \{message}")
    _ => fail("add failed")
  }
  let (second, _, _) = solver.solve() catch {
    @src.ParseError(message) => fail("solve failed: \{message}")
    _ => fail("solve failed")
  }
  assert_true(second is @src.Unsat)
  assert_true(solver.is_known_unsat())
  assert_eq(solver.clause_count(), 2)
  assert_eq(solver.solve_calls(), 2)
}

///|
test "empty clause marks the solver permanently unsatisfiable" {
  let solver = @src.Solver::new()
  solver.add_literals([]) catch {
    @src.ParseError(message) => fail("add failed: \{message}")
    _ => fail("add failed")
  }
  let (result, _, core) = solver.solve() catch {
    @src.ParseError(message) => fail("solve failed: \{message}")
    _ => fail("solve failed")
  }
  assert_true(result is @src.Unsat)
  assert_true(core.is_empty())
  assert_true(solver.is_known_unsat())
  let (again, stats, _) = solver.solve() catch {
    @src.ParseError(message) => fail("solve failed: \{message}")
    _ => fail("solve failed")
  }
  assert_true(again is @src.Unsat)
  assert_eq(stats.conflicts, 0)
}

///|
test "incremental results match one-shot solve on random formulas" {
  for round in 0..<30 {
    let clauses = random_cnf(round + 7, 8, 34)
    let (one_shot, _, _) = @src.solve(clauses) catch {
      @src.ParseError(message) => fail("solve failed: \{message}")
      _ => fail("solve failed")
    }
    let solver = @src.Solver::new()
    for clause in clauses {
      solver.add_clause(clause) catch {
        @src.ParseError(message) => fail("add failed: \{message}")
        _ => fail("add failed")
      }
    }
    let (first, _, _) = solver.solve() catch {
      @src.ParseError(message) => fail("solve failed: \{message}")
      _ => fail("solve failed")
    }
    assert_true(same_result(one_shot, first))
    match first {
      Sat(model) => assert_true(model_satisfies(clauses, model))
      _ => ()
    }
    // 第二次求解复用上次学习库，结论必须保持不变。
    let (second, _, _) = solver.solve() catch {
      @src.ParseError(message) => fail("solve failed: \{message}")
      _ => fail("solve failed")
    }
    assert_true(same_result(first, second))
    match second {
      Sat(model) => assert_true(model_satisfies(clauses, model))
      _ => ()
    }
  }
}

///|
test "incremental assumptions match one-shot assumptions" {
  for round in 0..<20 {
    let clauses = random_cnf(round + 101, 6, 20)
    let assumptions : Array[@src.Literal] = [
      @src.literal(1, negated=round % 2 == 1),
      @src.literal(2),
    ]
    let (expected, _, _, _) = @src.solve_with_assumptions(clauses, assumptions) catch {
      @src.ParseError(message) => fail("solve failed: \{message}")
      _ => fail("solve failed")
    }
    let solver = @src.Solver::new()
    for clause in clauses {
      solver.add_clause(clause) catch {
        @src.ParseError(message) => fail("add failed: \{message}")
        _ => fail("add failed")
      }
    }
    let (actual, _, core) = solver.solve(assumptions~) catch {
      @src.ParseError(message) => fail("solve failed: \{message}")
      _ => fail("solve failed")
    }
    assert_true(same_result(expected, actual))
    if expected is @src.Unsat {
      for lit in core {
        assert_true(assumptions.contains(lit))
      }
      let (checked, _, _, _) = @src.solve_with_assumptions(clauses, core)
      assert_true(checked is @src.Unsat)
    }
  }
}

///|
test "learnt clauses persist and can be cleared" {
  let clauses = @src.parse_dimacs(
    "p cnf 4 8\n1 2 0\n-1 3 0\n-3 4 0\n-4 2 0\n-2 -3 0\n1 -4 0\n-1 -2 3 0\n2 3 4 0\n",
  )
  let solver = @src.Solver::new()
  for clause in clauses {
    solver.add_clause(clause) catch {
      @src.ParseError(message) => fail("add failed: \{message}")
      _ => fail("add failed")
    }
  }
  let _ = solver.solve() catch {
    @src.ParseError(message) => fail("solve failed: \{message}")
    _ => fail("solve failed")
  }
  let learnt = solver.learnt_clause_count()
  assert_true(learnt >= 0)
  solver.clear_learnts()
  assert_eq(solver.learnt_clause_count(), 0)
  let _ = solver.solve() catch {
    @src.ParseError(message) => fail("solve failed: \{message}")
    _ => fail("solve failed")
  }
  assert_true(solver.learnt_clause_count() >= 0)
}

///|
test "max_learnts caps the persistent library" {
  let solver = @src.Solver::new(max_learnts=3)
  let clauses = @src.parse_dimacs(
    "p cnf 5 10\n1 2 3 0\n-1 2 4 0\n-2 3 5 0\n-3 -4 5 0\n1 -5 0\n-1 -2 0\n2 -3 0\n3 4 0\n-4 5 0\n1 4 -5 0\n",
  )
  for clause in clauses {
    solver.add_clause(clause) catch {
      @src.ParseError(message) => fail("add failed: \{message}")
      _ => fail("add failed")
    }
  }
  let _ = solver.solve() catch {
    @src.ParseError(message) => fail("solve failed: \{message}")
    _ => fail("solve failed")
  }
  assert_true(solver.learnt_clause_count() <= 3)
}

///|
test "reset clears clauses, statistics and learned state" {
  let solver = @src.Solver::new()
  solver.add_literals([@src.literal(1)]) catch {
    @src.ParseError(message) => fail("add failed: \{message}")
    _ => fail("add failed")
  }
  let _ = solver.solve() catch {
    @src.ParseError(message) => fail("solve failed: \{message}")
    _ => fail("solve failed")
  }
  solver.reset()
  assert_eq(solver.clause_count(), 0)
  assert_eq(solver.learnt_clause_count(), 0)
  assert_eq(solver.solve_calls(), 0)
  assert_false(solver.is_known_unsat())
  assert_eq(solver.cumulative_statistics().conflicts, 0)
}

///|
test "add_clause rejects learnt clauses and invalid variables" {
  let solver = @src.Solver::new()
  @test.assert_raise(() => {
    solver.add_clause(@src.make_learnt_clause([@src.literal(1)]))
  })
  @test.assert_raise(() => solver.add_literals([@src.literal(0)]))
  assert_eq(solver.clause_count(), 0)
}
