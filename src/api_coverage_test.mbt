///|
test "new_solver matches Solver::new on a small formula" {
  let fast = @src.new_solver()
  let reference = @src.Solver::new()
  fast.add_literals([@src.literal(1)])
  reference.add_literals([@src.literal(1)])
  fast.add_literals([@src.literal(1, negated=true), @src.literal(2)])
  reference.add_literals([@src.literal(1, negated=true), @src.literal(2)])
  let (fast_result, fast_stats, _) = fast.solve()
  let (reference_result, reference_stats, _) = reference.solve()
  assert_true(fast_result is @src.Sat(_))
  assert_true(reference_result is @src.Sat(_))
  assert_eq(fast.clause_count(), 2)
  assert_eq(reference.clause_count(), 2)
  assert_eq(fast_stats.conflicts, reference_stats.conflicts)
  assert_eq(fast_stats.propagations, reference_stats.propagations)
  assert_eq(fast_stats.decisions, reference_stats.decisions)
  match (fast_result, reference_result) {
    (@src.Sat(fast_model), @src.Sat(reference_model)) => {
      assert_eq(fast_model.length(), reference_model.length())
      for index in 0..<fast_model.length() {
        assert_true(fast_model[index] == reference_model[index])
      }
    }
    _ => fail("expected matching SAT results")
  }
}

///|
test "NQueens type exposes size and encodes four queens" {
  let q : @src.NQueens = @src.n_queens(4)
  assert_eq(q.size, 4)
  let (clauses, variables) = @src.encode_n_queens(q)
  assert_eq(variables, 16)
  assert_true(clauses.length() > 0)
}

///|
test "PreprocessResult exposes simplification statistics" {
  let clauses = [
    @src.make_clause([@src.literal(1)]),
    @src.make_clause([@src.literal(1, negated=true), @src.literal(2)]),
    @src.make_clause([@src.literal(2, negated=true), @src.literal(3)]),
  ]
  let result : @src.PreprocessResult = @src.preprocess(clauses)
  assert_false(result.unsat)
  assert_eq(result.clauses.length(), 0)
  assert_eq(result.assignments.length(), 3)
  assert_eq(result.removed_clauses, 3)
  assert_eq(result.removed_literals, 5)
  assert_true(result.assignments[0] == @src.literal(1))
}

///|
test "ProofStep covers Add and Final variants" {
  let sat_clauses = @src.parse_dimacs("p cnf 3 2\n-1 -2 3 0\n-1 -2 -3 0\n")
  let (sat_result, _, sat_proof) = @src.solve(sat_clauses)
  let sat_proof : Array[@src.ProofStep] = sat_proof
  assert_true(sat_result is @src.Sat(_))
  let mut saw_add = false
  for step in sat_proof {
    match step {
      @src.Add(literals) => {
        saw_add = true
        assert_true(literals.length() > 0)
      }
      @src.Final => fail("SAT trace must not contain Final")
    }
  }
  assert_true(saw_add)
  let unsat_clauses = @src.parse_dimacs(
    "p cnf 2 4\n1 2 0\n1 -2 0\n-1 2 0\n-1 -2 0\n",
  )
  let (unsat_result, _, unsat_proof) = @src.solve(unsat_clauses)
  let unsat_proof : Array[@src.ProofStep] = unsat_proof
  assert_true(unsat_result is @src.Unsat)
  let mut saw_final = false
  for step in unsat_proof {
    match step {
      @src.Add(_) => ()
      @src.Final => saw_final = true
    }
  }
  assert_true(saw_final)
  assert_true(unsat_proof[unsat_proof.length() - 1] is @src.Final)
}

///|
test "Statistics exposes solver counters" {
  let clauses = @src.parse_dimacs("p cnf 3 2\n-1 -2 3 0\n-1 -2 -3 0\n")
  let (result, raw_stats, _) = @src.solve(clauses)
  let stats : @src.Statistics = raw_stats
  assert_true(result is @src.Sat(_))
  assert_eq(stats.conflicts, 1)
  assert_true(stats.propagations >= 1)
  assert_true(stats.decisions >= 1)
  assert_eq(stats.restarts, 0)
  assert_true(stats.learnt_clauses >= 1)
  assert_true(stats.deleted_clauses >= 0)
  assert_true(stats.peak_learnt_clauses >= 0)
  assert_true(stats.preprocessed_clauses >= 0)
  assert_true(stats.preprocessed_literals >= 0)
  assert_true(stats.eliminated_variables >= 0)
}

///|
test "Sudoku type exposes size and givens and encodes nine by nine" {
  let s : @src.Sudoku = @src.sudoku(9, Array::make(81, 0))
  assert_eq(s.size, 9)
  assert_eq(s.givens.length(), 81)
  s.givens[0] = 5
  let (clauses, variables) = @src.encode_sudoku(s)
  assert_eq(variables, 729)
  assert_true(clauses.length() > 0)
}
