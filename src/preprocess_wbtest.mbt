///|
fn preprocess_bounded(
  input : Array[Clause],
  max_var~ : Int32,
  enable_bve~ : Bool = true,
  ssr_budget~ : Int32 = 20_000,
  bve_budget~ : Int32 = 20_000,
  deadline~ : Deadline? = None,
) -> BoundedPreprocessResult raise {
  let (clauses, observed_max) = pp_normalize(input)
  let max_var = if max_var > observed_max { max_var } else { observed_max }
  preprocess_bounded_normalized(
    clauses,
    max_var,
    enable_bve~,
    ssr_budget~,
    bve_budget~,
    deadline~,
  )
}

///|
fn pp_test_clauses(input : Array[Array[Int32]]) -> Array[Clause] {
  input.map(fn(clause) {
    make_clause(
      clause.map(fn(lit) {
        if lit < 0 {
          literal(-lit, negated=true)
        } else {
          literal(lit)
        }
      }),
    )
  })
}

///|
fn pp_test_model(max_var : Int32, mask : Int32) -> Array[Literal] {
  Array::makei(max_var, fn(index) {
    literal(index + 1, negated=(mask & (1 << index)) == 0)
  })
}

///|
test "bounded SSR skips a near miss and strengthens only the matching target" {
  let input = pp_test_clauses([[1, 2], [-1, 3, 4], [-1, 2, 5]])
  let capped = preprocess_bounded(
    input,
    max_var=5,
    enable_bve=false,
    ssr_budget=1,
  )
  assert_eq(capped.clauses, input)
  let reduced = preprocess_bounded(
    input,
    max_var=5,
    enable_bve=false,
    ssr_budget=2,
  )
  assert_eq(reduced.clauses, pp_test_clauses([[1, 2], [-1, 3, 4], [2, 5]]))
  assert_true(reduced.assignments.is_empty())
  assert_true(reduced.eliminations.is_empty())
  assert_eq(input, pp_test_clauses([[1, 2], [-1, 3, 4], [-1, 2, 5]]))
}

///|
test "bounded SSR propagates newly shortened units while retaining equivalence" {
  let input = pp_test_clauses([[1, 2], [-1, 2], [-2, 3, 4]])
  let baseline = preprocess(input)
  assert_eq(baseline.clauses, input)
  assert_true(baseline.assignments.is_empty())
  let reduced = preprocess_bounded(input, max_var=4, enable_bve=false)
  assert_false(reduced.unsat)
  assert_eq(reduced.clauses, pp_test_clauses([[3, 4]]))
  assert_eq(reduced.assignments, [literal(2)])
  let equivalent = reduced.clauses.copy()
  equivalent.push(make_clause(reduced.assignments))
  for mask in 0..<16 {
    let model = pp_test_model(4, mask)
    assert_eq(satisfies(input, model), satisfies(equivalent, model))
  }
}

///|
test "bounded BVE reconstructs chained pivots in reverse order" {
  // x1 elimination introduces (x2 or x3); x2 elimination introduces (x3 or x4).
  // Given x3=false, x4=true, reverse replay must compute x2 before x1.
  let input = pp_test_clauses([[1, 2], [-1, 3], [-2, 4]])
  let reduced = preprocess_bounded(input, max_var=6, ssr_budget=0, bve_budget=7)
  assert_false(reduced.unsat)
  assert_eq(reduced.clauses, pp_test_clauses([[3, 4]]))
  assert_eq(reduced.eliminations.length(), 2)
  assert_eq(reduced.eliminations[0].default_literal, literal(1, negated=true))
  assert_eq(reduced.eliminations[1].default_literal, literal(2, negated=true))
  let model = pp_test_model(4, 8)
  let replayed = reconstruct_preprocessed_model(reduced, model)
  assert_eq(replayed, pp_test_model(6, 10))
  assert_true(satisfies(input, replayed))
}

///|
test "bounded BVE reconstructs pivots after both rounds of root assignments" {
  let input = pp_test_clauses([[4], [1, 2, -4], [-1, 2], [-2, 3]])
  let reduced = preprocess_bounded(input, max_var=4, ssr_budget=0, bve_budget=3)
  assert_false(reduced.unsat)
  assert_true(reduced.clauses.is_empty())
  assert_eq(reduced.assignments, [literal(4), literal(2), literal(3)])
  assert_eq(reduced.eliminations.length(), 1)
  let model = reconstruct_preprocessed_model(reduced, [])
  assert_eq(model, pp_test_model(4, 14))
  assert_true(satisfies(input, model))
}

///|
test "bounded BVE discards tautologies and deduplicates reordered resolvents" {
  let input = pp_test_clauses([[1, 2, 3], [1, 3, 2], [-1, -2, 4], [-1, 5]])
  let reduced = preprocess_bounded(input, max_var=5, ssr_budget=0, bve_budget=8)
  assert_false(reduced.unsat)
  assert_eq(reduced.clauses, pp_test_clauses([[2, 3, 5]]))
  assert_eq(reduced.eliminations.length(), 1)
  for mask in 0..<32 {
    let model = pp_test_model(5, mask)
    if satisfies(reduced.clauses, model) {
      assert_true(
        satisfies(input, reconstruct_preprocessed_model(reduced, model)),
      )
    }
  }
}

///|
fn pp_test_bve_reject(input : Array[Clause], budget : Int32) -> Unit raise {
  let reduced = preprocess_bounded(
    input,
    max_var=0,
    ssr_budget=0,
    bve_budget=budget,
  )
  assert_false(reduced.unsat)
  assert_eq(reduced.clauses, input)
  assert_true(reduced.eliminations.is_empty())
}

///|
test "bounded BVE commits no partial result on budget exhaustion or growth" {
  // Two of four pairs fit the work budget, but no partial elimination is safe.
  pp_test_bve_reject(pp_test_clauses([[1, 2], [1, 3], [-1, 4], [-1, 5]]), 6)
  // Seven distinct resolvents would replace only six parents.
  pp_test_bve_reject(
    pp_test_clauses([[1, 2], [1, 3], [1, 4], [-1, 5], [-1, 6], [-1, 7]]),
    13,
  )
  // Here the count could fit, but three resolvents already exceed the old width sum.
  pp_test_bve_reject(
    pp_test_clauses([
      [1, 2, 3, 4],
      [1, 5, 6, 7],
      [-1, 8, 9, 10],
      [-1, 11, 12, 13],
    ]),
    7,
  )
  let too_wide = pp_test_clauses([
    [1, 2, 3, 4, 5, 6, 7, 8, 9, 10],
    [-1, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20],
  ])
  pp_test_bve_reject(too_wide, 3)
}

///|
test "bounded BVE rejects high occurrence and pair counts" {
  let high_degree = Array::makei(17, fn(index) {
    make_clause([literal(1), literal(index + 2)])
  })
  pp_test_bve_reject(high_degree, 17)
  let many_pairs = Array::makei(17, fn(index) {
    make_clause([literal(1, negated=index >= 9), literal(index + 2)])
  })
  pp_test_bve_reject(many_pairs, 17)
}

///|
test "bounded BVE handles pure variables and completes absent model variables" {
  let input = pp_test_clauses([[1, 2], [-3, -4], [10, -10]])
  let reduced = preprocess_bounded(input, max_var=12)
  assert_false(reduced.unsat)
  assert_true(reduced.clauses.is_empty())
  assert_eq(reduced.eliminations.length(), 2)
  let model = reconstruct_preprocessed_model(reduced, [])
  assert_eq(model, pp_test_model(12, 1))
  assert_true(satisfies(input, model))
  let observed = preprocess_bounded(input, max_var=0)
  assert_eq(reconstruct_preprocessed_model(observed, []).length(), 10)
}

///|
test "bounded BVE keeps an empty resolvent and reports UNSAT" {
  let input = pp_test_clauses([[1, 2], [1, -2], [-1, 2], [-1, -2]])
  assert_false(preprocess(input).unsat)
  let bve = preprocess_bounded(input, max_var=2, ssr_budget=0)
  assert_true(bve.unsat)
  assert_eq(bve.eliminations.length(), 2)
  let ssr = preprocess_bounded(input, max_var=2, enable_bve=false)
  assert_true(ssr.unsat)
  assert_true(ssr.eliminations.is_empty())
}

///|
fn pp_test_generated(seed : Int32, max_var : Int32) -> Array[Clause] {
  let mut state = seed
  let clauses : Array[Clause] = []
  for index in 0..<(4 + seed % 19) {
    let width = if seed % 8 == 0 && index == 0 { 1 } else { 2 + state / 16 % 3 }
    let literals : Array[Literal] = []
    for _ in 0..<width {
      state = (state * 25173 + 13849) % 65536
      let variable = state / 16 % max_var + 1
      literals.push(literal(variable, negated=state / 256 % 2 == 1))
    }
    clauses.push(make_clause(literals))
  }
  clauses
}

///|
test "bounded preprocessing agrees with exhaustive truth tables and extends every reduced model" {
  let max_var = 5
  for seed in 1..<=128 {
    let original = pp_test_generated(seed, max_var)
    for mode in 0..<4 {
      let reduced = preprocess_bounded(
        original,
        max_var~,
        enable_bve=mode != 0,
        ssr_budget=if mode == 1 { 0 } else if mode == 3 { 3 } else { 20_000 },
        bve_budget=if mode == 3 { 8 } else { 20_000 },
      )
      let mut original_sat = false
      let mut reduced_sat = false
      for mask in 0..<(1 << max_var) {
        let model = pp_test_model(max_var, mask)
        let original_accepts = satisfies(original, model)
        let reduced_accepts = !reduced.unsat &&
          satisfies(reduced.clauses, model)
        original_sat = original_sat || original_accepts
        reduced_sat = reduced_sat || reduced_accepts
        if original_accepts {
          assert_true(
            reduced_accepts,
            msg="model rejected: seed=\{seed}, mode=\{mode}, mask=\{mask}",
          )
        }
        if mode == 0 {
          let fixed_values_match = reduced.assignments.all(fn(lit) {
            lit == model[lit.variable - 1]
          })
          assert_eq(original_accepts, reduced_accepts && fixed_values_match)
        }
        if reduced_accepts {
          let reconstructed = reconstruct_preprocessed_model(reduced, model)
          assert_eq(reconstructed.length(), max_var)
          assert_true(
            satisfies(original, reconstructed),
            msg="model replay failed: seed=\{seed}, mode=\{mode}, mask=\{mask}",
          )
        }
      }
      assert_eq(original_sat, reduced_sat, msg="seed=\{seed}, mode=\{mode}")
    }
  }
}

///|
test "normalized preprocessing agrees with the public root propagator" {
  for seed in 1..<=128 {
    let original = pp_test_generated(seed, 5)
    let (normalized, max_var) = pp_normalize(original)
    let basic = preprocess(normalized)
    let fast = preprocess_normalized(normalized, max_var)
    assert_eq(fast.unsat, basic.unsat)
    assert_eq(fast.clauses, basic.clauses)
    assert_eq(fast.removed_clauses, basic.removed_clauses)
    assert_eq(fast.removed_literals, basic.removed_literals)
    if !fast.unsat {
      assert_eq(fast.assignments.length(), basic.assignments.length())
      assert_true(
        fast.assignments.all(fn(lit) { basic.assignments.contains(lit) }),
      )
    }
  }
}

///|
fn pp_test_reverse_chain(size : Int32) -> Array[Clause] {
  let clauses = Array::makei(size - 1, fn(index) {
    let from = size - index
    make_clause([literal(from, negated=true), literal(from - 1)])
  })
  clauses.push(make_clause([literal(size)]))
  clauses
}

///|
test "normalized propagation closes a long reverse-ordered unit chain" {
  let size = 10_000
  let input = pp_test_reverse_chain(size)
  let result = preprocess_normalized(input, size)
  assert_false(result.unsat)
  assert_true(result.clauses.is_empty())
  assert_eq(result.removed_clauses, size)
  assert_eq(result.removed_literals, size * 2 - 1)
  assert_eq(result.assignments.length(), size)
  for index, lit in result.assignments {
    assert_eq(lit, literal(size - index))
  }
}

///|
test "preprocessing cooperates with deadline without hiding a trivial conflict" {
  let expired = Some(make_deadline(milliseconds=0))
  let conflict = pp_test_clauses([[]])
  assert_true(preprocess_normalized(conflict, 0, deadline=expired).unsat)
  assert_true(
    preprocess_bounded_normalized(conflict, 0, deadline=expired).unsat,
  )
  let input = pp_test_reverse_chain(10_000)
  let classic_timed_out = try {
    ignore(preprocess_normalized(input, 10_000, deadline=expired))
    false
  } catch {
    PpDeadline(reason) => reason.contains("墙钟截止时间")
    err => raise err
  }
  assert_true(classic_timed_out)
  let bounded_timed_out = try {
    ignore(preprocess_bounded_normalized(input, 10_000, deadline=expired))
    false
  } catch {
    PpDeadline(reason) => reason.contains("墙钟截止时间")
    err => raise err
  }
  assert_true(bounded_timed_out)
  assert_true(preprocess_normalized(input, 10_000).clauses.is_empty())
}

///|
test "bounded statistics exclude normalization and normalized input stays unchanged" {
  let input = pp_test_clauses([[1, 2, 2], [-1, 2], [3, -3]])
  let (normalized, max_var) = pp_normalize(input)
  let reduced = preprocess_bounded_normalized(
    normalized,
    max_var,
    enable_bve=false,
  )
  assert_eq(reduced.removed_clauses, 2)
  assert_eq(reduced.removed_literals, 4)
  assert_true(reduced.clauses.is_empty())
  assert_eq(normalized, pp_test_clauses([[1, 2], [-1, 2]]))
  let base = preprocess(input)
  assert_eq(base.removed_clauses, 1)
  assert_eq(base.removed_literals, 3)
}
