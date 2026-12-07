///|
test "debug internal" {
  let input = [
    make_clause([literal(1)]),
    make_clause([literal(1), literal(2)]),
    make_clause([literal(1, negated=true), literal(2)]),
  ]
  let (clauses, max_var) = normalize_clauses(input)
  assert_eq(max_var, 2)
  let assign = Array::makei(max_var, fn(_) { -1 })
  let levels = Array::makei(max_var, fn(_) { 0 })
  let reasons = Array::makei(max_var, fn(_) { -1 })
  let store = ClauseStore::from_clauses(clauses)
  let watches : @hashmap.HashMap[Int32, Array[Int32]] = @hashmap.HashMap([])
  let trail : Array[Int32] = []
  let qhead = @ref.Ref(0)
  assign[0] = 1
  trail.push(lit_code(literal(1)))
  add_watch(
    watches,
    negate_lit(clauses[1].literals[0]),
    clauses[1].literals[1],
    1,
  )
  add_watch(
    watches,
    negate_lit(clauses[1].literals[1]),
    clauses[1].literals[0],
    1,
  )
  add_watch(
    watches,
    negate_lit(clauses[2].literals[0]),
    clauses[2].literals[1],
    2,
  )
  add_watch(
    watches,
    negate_lit(clauses[2].literals[1]),
    clauses[2].literals[0],
    2,
  )
  assert_eq(lit_code(literal(1)), 2)
  assert_eq(lit_code(negate_lit(literal(1))), 3)
  assert_eq(watches.get_or_default(lit_code(literal(1)), []), [2, 4])

  let conflict = propagate(
    watches, store, assign, levels, reasons, trail, qhead, 0, true,
  )
  assert_eq(conflict, None)
  assert_eq(assign, [1, 1])
  assert_eq(trail, [2, 4])
}

///|
test "undefined literal is neither true nor false" {
  let assign = [-1, -1]
  assert_eq(lit_value_code(assign, lit_code(literal(1))), 0)
  assert_eq(lit_value_code(assign, lit_code(literal(1, negated=true))), 0)
  assign[0] = 0
  assign[1] = 1
  assert_eq(lit_value_code(assign, lit_code(literal(1))), -1)
  assert_eq(lit_value_code(assign, lit_code(literal(1, negated=true))), 1)
  assert_eq(lit_value_code(assign, lit_code(literal(2))), 1)
  assert_eq(lit_value_code(assign, lit_code(literal(2, negated=true))), -1)
}

///|
test "watch migration skips false literals and preserves two watches" {
  let clause = make_clause([literal(1), literal(2), literal(3), literal(4)])
  let clauses = [clause]
  let store = ClauseStore::from_clauses(clauses)
  let assign = [0, -1, -1, 0]
  let levels = [0, 0, 0, 0]
  let reasons = [-1, -1, -1, -1]
  let watches : @hashmap.HashMap[Int32, Array[Int32]] = @hashmap.HashMap([])
  let trail = [
    lit_code(literal(1, negated=true)),
    lit_code(literal(4, negated=true)),
  ]
  let qhead = @ref.Ref(0)

  add_watch(watches, negate_lit(literal(1)), literal(2), 0)
  add_watch(watches, negate_lit(literal(2)), literal(1), 0)
  assert_eq(
    propagate(watches, store, assign, levels, reasons, trail, qhead, 0, true),
    None,
  )
  assert_eq(store.to_literals(0)[0], literal(3))
  assert_eq(lit_value_code(assign, store.literals[store.offsets[0]]), 0)
  assert_eq(lit_value_code(assign, store.literals[store.offsets[0] + 1]), 0)
  assert_eq(watches.get_or_default(lit_code(negate_lit(literal(2))), []), [0, 2])
  assert_eq(watches.get_or_default(lit_code(negate_lit(literal(3))), []), [0, 4])
  assert_eq(watches.get_or_default(lit_code(negate_lit(literal(4))), []), [])
}

///|
test "root unsat formula uses watched propagation" {
  let clauses = [
    make_clause([literal(1, negated=true)]),
    make_clause([literal(3)]),
    make_clause([literal(2, negated=true)]),
    make_clause([literal(1), literal(2), literal(3, negated=true)]),
  ]
  let (result, stats, proof, _) = solve_internal(clauses, [], 100_000)
  if result is Sat(_) {
    fail("unexpected SAT: {result}, stats={stats}")
  }
  if result is Unknown(_) {
    fail("unexpected Unknown: {result}, stats={stats}")
  }
  assert_eq(stats.decisions, 0)
  assert_eq(stats.learnt_clauses, 0)
  assert_true(stats.conflicts >= 1)
  assert_true(proof[proof.length() - 1] is Final)
}

///|
test "unit learnt is enqueued at level zero and repeated root units are unique" {
  let clauses = [
    make_clause([literal(1)]),
    make_clause([literal(1)]),
    make_clause([literal(1), literal(2)]),
    make_clause([literal(1, negated=true), literal(2)]),
    make_clause([literal(2, negated=true)]),
  ]
  let (result, stats, _) = solve_core(clauses, [], 100_000, NoProof)
  assert_true(result is Unsat)
  assert_eq(stats.decisions, 0)
  assert_true(stats.learnt_clauses == 0)

  let (result, _, _) = solve_core(
    [
      make_clause([literal(1)]),
      make_clause([literal(1)]),
      make_clause([literal(1), literal(2)]),
    ],
    [],
    100_000,
    NoProof,
  )
  match result {
    Sat(model) => assert_eq(model, [literal(1), literal(2)])
    _ => fail("expected SAT")
  }
}

///|
test "sat model is checked against normalized input and every input clause" {
  let (result, _, _) = solve_core(
    [
      make_clause([literal(1), literal(1), literal(2, negated=true)]),
      make_clause([literal(1, negated=true), literal(1)]),
    ],
    [],
    100_000,
    NoProof,
  )
  match result {
    Sat(model) => assert_eq(model, [literal(1), literal(2)])
    _ => fail("expected SAT")
  }
}

///|
test "puzzle encodings solve four queens eight queens and sudoku" {
  let check_queens = fn(n : Int32, model : Array[Literal]) -> Unit raise {
    let positions = Array::makei(n, fn(_) { -1 })
    for lit in model {
      if !lit.negated {
        let row = (lit.variable - 1) / n
        let col = (lit.variable - 1) % n
        assert_eq(positions[row], -1, msg="queen model has duplicate row")
        positions[row] = col
      }
    }
    for row in 0..<n {
      let col = positions[row]
      assert_true(col >= 0, msg="queen model is missing a row")
      for other in (row + 1)..<n {
        let other_col = positions[other]
        assert_true(col != other_col)
        assert_true((col - other_col).abs() != other - row)
      }
    }
  }

  for n in [4, 8] {
    let (clauses, variables) = encode_n_queens(n_queens(n))
    assert_eq(variables, n * n)
    let (result, _, _) = solve_core(clauses, [], 100_000, NoProof)
    match result {
      Sat(model) => check_queens(n, model)
      Unsat => fail("unexpected queens \{n}: unsat")
      Unknown(reason) => fail("unexpected queens \{n}: \{reason}")
    }
  }

  let givens = [
    5, 3, 0, 0, 7, 0, 0, 0, 0, 6, 0, 0, 1, 9, 5, 0, 0, 0, 0, 9, 8, 0, 0, 0, 0, 6,
    0, 8, 0, 0, 0, 6, 0, 0, 0, 3, 4, 0, 0, 8, 0, 3, 0, 0, 1, 7, 0, 0, 0, 2, 0, 0,
    0, 6, 0, 6, 0, 0, 0, 0, 2, 8, 0, 0, 0, 0, 4, 1, 9, 0, 0, 5, 0, 0, 0, 0, 8, 0,
    0, 7, 9,
  ]
  let (clauses, variables) = encode_sudoku(sudoku(9, givens))
  assert_eq(variables, 729)
  let (result, _, _) = solve_core(clauses, [], 200_000, NoProof)
  match result {
    Sat(model) => {
      assert_eq(model.length(), 729)
      let grid = Array::make(81, 0)
      for lit in model {
        if !lit.negated {
          let index = (lit.variable - 1) / 9
          grid[index] = (lit.variable - 1) % 9 + 1
        }
      }
      for row in 0..<9 {
        for col in 0..<9 {
          let value = grid[row * 9 + col]
          assert_true(value >= 1 && value <= 9)
          let given = givens[row * 9 + col]
          assert_true(given == 0 || given == value)
          for other in 0..<9 {
            if other != col {
              assert_true(value != grid[row * 9 + other])
            }
            if other != row {
              assert_true(value != grid[other * 9 + col])
            }
          }
        }
      }
    }
    Unsat => fail("sudoku unexpectedly UNSAT")
    Unknown(reason) => fail("sudoku unknown: \{reason}")
  }
}

///|
test "vsids heap pops by activity then variable id" {
  let activity = Array::make(5, 0.0)
  activity[0] = 1.0
  activity[1] = 2.0
  activity[3] = 2.0
  activity[4] = 3.0
  let order = var_heap_new(5)
  for v in 1..<=5 {
    var_heap_insert(activity, order, v)
  }
  let expected = [5, 2, 4, 1, 3]
  for item in expected {
    assert_eq(var_heap_pop(activity, order), Some(item))
  }
  assert_eq(var_heap_pop(activity, order), None)
}

///|
test "vsids heap bump restores heap order" {
  let activity = Array::make(5, 0.0)
  let order = var_heap_new(5)
  for v in 1..<=5 {
    var_heap_insert(activity, order, v)
  }
  var_heap_bump(activity, order, 3, 5.0)
  let expected = [3, 1, 2, 4, 5]
  for item in expected {
    assert_eq(var_heap_pop(activity, order), Some(item))
  }
}

///|
test "learnt database reduction keeps protected clauses" {
  let clauses : Array[Clause] = [
    make_clause([literal(1)]),
    make_learnt_clause([literal(1)]),
    make_learnt_clause([literal(1), literal(2)]),
    make_learnt_clause([literal(1), literal(2), literal(3)]),
    make_learnt_clause([literal(1), literal(2), literal(4)]),
    make_learnt_clause([literal(1), literal(2), literal(5)]),
    make_learnt_clause([literal(1), literal(2), literal(6)]),
  ]
  let lbds = [1, 1, 9, 2, 8, 8, 8]
  let reasons = [5, -1, 0]
  let watched = [2, 4, 3, 4, 4, 4, 5, 4, 6, 4]
  let watches : @hashmap.HashMap[Int32, Array[Int32]] = @hashmap.HashMap([
    (3, watched),
  ])
  let expected = [
    clauses[0],
    clauses[1],
    clauses[2],
    clauses[3],
    clauses[5],
    clauses[6],
  ]
  let store = ClauseStore::from_clauses(clauses)
  let deleted : Array[String] = []
  let removed = reduce_learnts(
    store,
    lbds,
    watches,
    reasons,
    1,
    6,
    Drup(fn(line) { deleted.push(line) }),
    aggressive=true,
  )
  assert_eq(removed, 1)
  assert_eq(store.count, 6)
  let mut ci = 0
  while ci < store.count {
    assert_eq(store.to_clause(ci), expected[ci])
    ci += 1
  }
  assert_eq(lbds, [1, 1, 9, 2, 8, 8])
  assert_eq(watched, [2, 4, 3, 4, 4, 4, 5, 4])
  assert_eq(reasons, [4, -1, 0])
  assert_eq(deleted, ["d 1 2 4 0\n"])

  // 第二次压缩仍从原始子句之后开始，原因与 watch 继续使用新下标。
  let removed = reduce_learnts(
    store,
    lbds,
    watches,
    reasons,
    1,
    3,
    NoProof,
    aggressive=true,
  )
  assert_eq(removed, 1)
  assert_eq(store.count, 5)
  assert_eq(watched, [2, 4, 3, 4, 4, 4])
  assert_eq(reasons, [4, -1, 0])
}
