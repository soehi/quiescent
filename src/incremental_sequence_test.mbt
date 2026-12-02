///|
fn sequence_random(state : @ref.Ref[Int64], bound : Int32) -> Int32 {
  state.val = state.val * 48_271L % 2_147_483_647L
  (state.val % bound.to_int64()).to_int()
}

///|
fn sequence_literal(state : @ref.Ref[Int64]) -> @src.Literal {
  let variable = sequence_random(state, 6) + 1
  @src.literal(variable, negated=sequence_random(state, 2) == 1)
}

///|
fn sequence_oracle(
  clauses : Array[@src.Clause],
  assumptions : Array[@src.Literal],
) -> Bool {
  for mask in 0..<64 {
    let model = Array::makei(6, fn(i) {
      @src.literal(i + 1, negated=(mask & (1 << i)) == 0)
    })
    let mut allowed = true
    for lit in assumptions {
      if model[lit.variable - 1] != lit {
        allowed = false
        break
      }
    }
    if allowed && @src.satisfies(clauses, model) {
      return true
    }
  }
  false
}

///|
test "stateful append and assumption sequences agree with exhaustive oracle" {
  let random = @ref.Ref(183_665L)
  for run in 0..<80 {
    let limit = [0, 2, 20, -1][run % 4]
    let solver = @src.Solver::new(max_learnts=limit)
    let formula : Array[@src.Clause] = []
    for step in 0..<18 {
      if step % 3 != 2 {
        let width = 1 + sequence_random(random, 4)
        let lits = Array::makei(width, fn(_) { sequence_literal(random) })
        let clause = @src.make_clause(lits)
        formula.push(clause)
        solver.add_clause(clause)
      }
      let len = sequence_random(random, 4)
      let assumptions = Array::makei(len, fn(_) { sequence_literal(random) })
      let expected = sequence_oracle(formula, assumptions)
      if step % 5 == 0 {
        let _ = solver.solve(assumptions~, budget=0)
      }
      if step == 9 && run % 2 == 0 {
        solver.clear_learnts()
        assert_eq(solver.learnt_clause_count(), 0)
      }
      let (result, _, core) = solver.solve(assumptions~)
      match result {
        @src.Sat(model) => {
          assert_true(expected)
          assert_true(@src.satisfies(formula, model))
          for lit in assumptions {
            assert_eq(model[lit.variable - 1], lit)
          }
          assert_true(core.is_empty())
        }
        @src.Unsat => {
          assert_false(expected)
          for lit in core {
            assert_true(assumptions.contains(lit))
          }
          assert_false(sequence_oracle(formula, core))
          if solver.is_known_unsat() {
            assert_false(sequence_oracle(formula, []))
          }
        }
        @src.Unknown(reason) =>
          fail("unexpected Unknown on six variables: \{reason}")
      }
      if limit >= 0 {
        // 条数是精简目标；根层赋值的原因子句会被锁定而保留。
        assert_true(solver.learnt_clause_count() <= limit + 6)
      }
    }
  }
}
