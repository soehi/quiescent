///|
fn reuse_random(state : @ref.Ref[Int64], bound : Int32) -> Int32 {
  state.val = state.val * 6_364_136_223_846_793_005L +
    1_442_695_040_888_963_407L
  ((state.val.abs() >> 17) % bound.to_int64()).to_int()
}

///|
test "appends interleave original and learnt clauses without breaking watches" {
  let random = @ref.Ref(2026L)
  for run in 0..<25 {
    let solver = @src.Solver::new(max_learnts=6)
    let accumulated : Array[@src.Clause] = []
    for round in 0..<12 {
      for _ in 0..<2 {
        let literals = Array::makei(3, fn(_) {
          let variable = reuse_random(random, 12) + 1
          @src.literal(variable, negated=reuse_random(random, 2) == 1)
        })
        let clause = @src.make_clause(literals)
        accumulated.push(clause)
        solver.add_clause(clause)
      }
      let assumptions = Array::makei(reuse_random(random, 3), fn(_) {
        let variable = reuse_random(random, 12) + 1
        @src.literal(variable, negated=reuse_random(random, 2) == 1)
      })
      let (incremental, _, core) = solver.solve(assumptions~) catch {
        @src.ParseError(message) => fail("incremental failed: \{message}")
        error => fail("incremental raised: \{error}")
      }
      let (expected, _, _, expected_core) = @src.solve_with_assumptions(
        accumulated, assumptions,
      ) catch {
        @src.ParseError(message) => fail("one-shot failed: \{message}")
        error => fail("one-shot raised: \{error}")
      }
      match (incremental, expected) {
        (@src.Unknown(reason), _) => fail("unexpected Unknown: \{reason}")
        (_, @src.Unknown(reason)) =>
          fail("unexpected one-shot Unknown: \{reason}")
        (@src.Sat(_), @src.Unsat) | (@src.Unsat, @src.Sat(_)) =>
          fail("incremental and one-shot disagree on round \{round} run \{run}")
        _ => ()
      }
      match incremental {
        @src.Sat(model) => {
          assert_true(@src.satisfies(accumulated, model))
          for lit in assumptions {
            assert_eq(model[lit.variable - 1], lit)
          }
        }
        @src.Unsat =>
          if core.is_empty() {
            assert_true(expected_core.is_empty())
          }
        @src.Unknown(reason) => fail("unexpected Unknown: \{reason}")
      }
    }
  }
}
