///|
/// 构造 PHP(pigeons, holes) 编码。pigeons = holes + 1 时不可满足。
fn learnt_limit_php(pigeons : Int32, holes : Int32) -> Array[@src.Clause] {
  let code = fn(pigeon : Int32, hole : Int32) { pigeon * holes + hole + 1 }
  let clauses : Array[@src.Clause] = []
  for pigeon in 0..<pigeons {
    let clause : Array[@src.Literal] = []
    for hole in 0..<holes {
      clause.push(@src.literal(code(pigeon, hole)))
    }
    clauses.push(@src.make_clause(clause))
  }
  for hole in 0..<holes {
    for pigeon in 0..<pigeons {
      for other in (pigeon + 1)..<pigeons {
        clauses.push(
          @src.make_clause([
            @src.literal(code(pigeon, hole), negated=true),
            @src.literal(code(other, hole), negated=true),
          ]),
        )
      }
    }
  }
  clauses
}

///|
test "learnt target counts the real peak before reduction" {
  let clauses = learnt_limit_php(8, 7)
  let (result, stats, _) = @src.solve(clauses, budget=200_000, max_learnts=100)
  assert_true(result is @src.Unsat)
  assert_true(stats.peak_learnt_clauses > 100)
  assert_true(stats.peak_learnt_clauses <= stats.learnt_clauses)
  assert_true(stats.deleted_clauses > 0)
}

///|
test "learnt limit -1 and the default 20000 agree on PHP(8,7)" {
  let clauses = learnt_limit_php(8, 7)
  let (unlimited, _, _) = @src.solve(clauses, budget=200_000, max_learnts=-1)
  let (default, _, _) = @src.solve(clauses, budget=200_000)
  assert_true(unlimited is @src.Unsat)
  assert_true(default is @src.Unsat)
}

///|
test "DRUP output stays well formed under the learnt limit" {
  let clauses = learnt_limit_php(8, 7)
  let lines : Array[String] = []
  let emit : (String) -> Unit raise = line => lines.push(line)
  let (result, _) = @src.solve_with_drup(
    clauses,
    emit~,
    budget=200_000,
    max_learnts=100,
  )
  assert_true(result is @src.Unsat)
  assert_true(!lines.is_empty())
  assert_true(lines.last() == Some("0\n"))
}
