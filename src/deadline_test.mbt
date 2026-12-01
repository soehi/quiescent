///|
/// 构造 PHP(pigeons, holes) 编码，用于产生需要非根层冲突的 UNSAT 实例。
fn php_clauses(pigeons : Int32, holes : Int32) -> Array[@src.Clause] {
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
test "wall-clock deadline returns Unknown instead of consuming the budget" {
  let (result, stats) = @src.solve_with_deadline(
    php_clauses(3, 2),
    deadline_ms=0,
    budget=100_000,
  ) catch {
    @src.ParseError(message) => fail("solve failed: \{message}")
    _ => fail("solve failed")
  }
  assert_true(
    result is @src.Unknown(reason) && reason.contains("墙钟截止时间"),
  )
  assert_true(stats.conflicts >= 1)
  assert_true(stats.conflicts <= 100_000)
}

///|
test "generous deadline keeps UNSAT and reports peak learnt clauses" {
  let (result, stats) = @src.solve_with_deadline(
    php_clauses(4, 3),
    deadline_ms=60_000,
  ) catch {
    @src.ParseError(message) => fail("solve failed: \{message}")
    _ => fail("solve failed")
  }
  assert_true(result is @src.Unsat)
  assert_true(stats.peak_learnt_clauses > 0)
  assert_true(stats.peak_learnt_clauses <= stats.learnt_clauses)
}

///|
test "negative wall-clock deadline is rejected" {
  let clauses = @src.parse_dimacs("p cnf 1 1\n1 0\n")
  @test.assert_raise(() => @src.solve_with_deadline(clauses, deadline_ms=-1))
}
