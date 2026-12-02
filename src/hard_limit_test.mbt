///|
/// 构造 PHP(pigeons, holes) 编码；pigeons = holes + 1 时不可满足。
fn hard_limit_php(pigeons : Int32, holes : Int32) -> Array[@src.Clause] {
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
fn hard_limit_has_final(proof : Array[@src.ProofStep]) -> Bool {
  for step in proof {
    match step {
      @src.Final => return true
      @src.Add(_) => ()
    }
  }
  false
}

///|
fn hard_limit_has_empty_line(lines : Array[String]) -> Bool {
  for line in lines {
    if line == "0\n" {
      return true
    }
  }
  false
}

///|
/// cap=1 时 PHP(7,6) 在第一次学习后即触及硬上限：返回 Unknown，没有任何最终
/// 空子句，学习条数不再增长。DRUP 同样只留下中间行。
test "hard cap 1 stops PHP(7,6) as Unknown without a final empty clause" {
  let clauses = hard_limit_php(7, 6)
  let (result, stats, proof) = @src.solve(
    clauses,
    budget=200_000,
    hard_max_learnts=1,
  )
  match result {
    @src.Unknown(reason) => assert_true(reason.contains("学习库硬上限 1"))
    _ => fail("cap=1 应返回 Unknown")
  }
  assert_true(stats.peak_learnt_clauses <= 1)
  assert_true(stats.learnt_clauses >= 1)
  assert_true(!hard_limit_has_final(proof))
  let lines : Array[String] = []
  let emit : (String) -> Unit raise = line => lines.push(line)
  let (drup_result, drup_stats) = @src.solve_with_drup(
    clauses,
    emit~,
    budget=200_000,
    hard_max_learnts=1,
  )
  assert_true(drup_result is @src.Unknown(_))
  assert_true(drup_stats.peak_learnt_clauses <= 1)
  assert_true(!hard_limit_has_empty_line(lines))
}

///|
/// cap=0 与完全不传参数逐字段一致；足够大的 cap 仍得到 UNSAT；DRUP 输出一致。
test "hard cap 0 preserves the default path and a large cap stays UNSAT" {
  let clauses = hard_limit_php(7, 6)
  let (default_result, default_stats, default_proof) = @src.solve(
    clauses,
    budget=200_000,
  )
  let (zero_result, zero_stats, zero_proof) = @src.solve(
    clauses,
    budget=200_000,
    hard_max_learnts=0,
  )
  assert_true(default_result is @src.Unsat)
  assert_eq(zero_result, default_result)
  assert_eq(zero_stats, default_stats)
  assert_eq(zero_proof, default_proof)
  let (large_result, large_stats, _) = @src.solve(
    clauses,
    budget=200_000,
    hard_max_learnts=20_000,
  )
  assert_true(large_result is @src.Unsat)
  assert_eq(large_stats, default_stats)
  let default_lines : Array[String] = []
  let (_, default_drup_stats) = @src.solve_with_drup(
    clauses,
    emit=fn(line) { default_lines.push(line) },
    budget=200_000,
  )
  let zero_lines : Array[String] = []
  let (_, zero_drup_stats) = @src.solve_with_drup(
    clauses,
    emit=fn(line) { zero_lines.push(line) },
    budget=200_000,
    hard_max_learnts=0,
  )
  assert_eq(zero_drup_stats, default_drup_stats)
  assert_eq(zero_lines, default_lines)
  assert_true(default_lines.last() == Some("0\n"))
}

///|
/// cap=10 与 cap=100 都在 PHP(7,6) 上返回 Unknown，且存活学习子句峰值不超过 cap。
test "hard cap 10 and 100 bound live learnt clauses on PHP(7,6)" {
  let clauses = hard_limit_php(7, 6)
  for cap in [10, 100] {
    let (result, stats, _) = @src.solve(
      clauses,
      budget=200_000,
      hard_max_learnts=cap,
    )
    match result {
      @src.Unknown(reason) =>
        assert_true(reason.contains("学习库硬上限 \{cap}"))
      _ => fail("cap 应返回 Unknown")
    }
    assert_true(stats.peak_learnt_clauses <= cap)
    assert_true(stats.deleted_clauses > 0)
  }
}

///|
/// 硬上限独立于软目标：`max_learnts=-1` 取消软限制时硬上限仍生效。
test "hard cap applies even when the soft max_learnts target is disabled" {
  let clauses = hard_limit_php(7, 6)
  let (result, stats, _) = @src.solve(
    clauses,
    budget=200_000,
    max_learnts=-1,
    hard_max_learnts=5,
  )
  assert_true(result is @src.Unknown(_))
  assert_true(stats.peak_learnt_clauses <= 5)
}

///|
/// 负的硬上限在一次性入口抛出 ParseError。
test "negative hard cap raises ParseError on one-shot entry points" {
  let clauses = hard_limit_php(2, 1)
  let solve_message = try {
    let _ = @src.solve(clauses, hard_max_learnts=-1)
    "<no error>"
  } catch {
    @src.ParseError(message) => message
    error => "<unexpected error: \{error}>"
  }
  assert_true(solve_message.contains("hard_max_learnts"))
  let without_proof_message = try {
    let _ = @src.solve_without_proof(clauses, hard_max_learnts=-1)
    "<no error>"
  } catch {
    @src.ParseError(message) => message
    error => "<unexpected error: \{error}>"
  }
  assert_true(without_proof_message.contains("hard_max_learnts"))
  let drup_message = try {
    let _ = @src.solve_with_drup(
      clauses,
      emit=fn(_) { () },
      hard_max_learnts=-1,
    )
    "<no error>"
  } catch {
    @src.ParseError(message) => message
    error => "<unexpected error: \{error}>"
  }
  assert_true(drup_message.contains("hard_max_learnts"))
}

///|
/// 有界预处理的提前返回（显式空子句）不得绕过负硬上限校验。
test "bounded preprocess does not bypass the negative hard cap check" {
  let clauses : Array[@src.Clause] = [@src.make_clause([])]
  let empty_clause_message = try {
    let _ = @src.solve_without_proof(
      clauses,
      budget=100_000,
      bounded_preprocess=true,
      hard_max_learnts=-1,
    )
    "<no error>"
  } catch {
    @src.ParseError(message) => message
    error => "<unexpected error: \{error}>"
  }
  assert_true(empty_clause_message.contains("hard_max_learnts"))
}

///|
/// 正常有界预处理加上 cap=0（关闭）仍按原语义返回 UNSAT。
test "bounded preprocess with hard cap 0 stays UNSAT" {
  let clauses = hard_limit_php(3, 2)
  let (result, _) = @src.solve_without_proof(
    clauses,
    budget=200_000,
    bounded_preprocess=true,
    hard_max_learnts=0,
  ) catch {
    error => fail("bounded preprocess 不应失败：\{error}")
  }
  assert_true(result is @src.Unsat)
}

///|
/// `Solver::set_hard_max_learnts` 拒绝负数且不改变既有设置。
test "Solver::set_hard_max_learnts rejects a negative cap" {
  let solver = @src.Solver::new()
  let message = try {
    solver.set_hard_max_learnts(-1)
    "<no error>"
  } catch {
    @src.ParseError(message) => message
    error => "<unexpected error: \{error}>"
  }
  assert_true(message.contains("hard_max_learnts"))
  solver.set_hard_max_learnts(0) catch {
    error => fail("cap=0 不应失败：\{error}")
  }
}

///|
/// 增量路径：set 后 solve 返回 Unknown，学习条数受限于 cap；clear_learnts 后
/// 调大 cap 可继续并得到 UNSAT。reset 同样保留可重新设置的硬上限。
test "Solver hard cap returns Unknown then clear and a larger cap finish UNSAT" {
  let clauses = hard_limit_php(7, 6)
  let solver = @src.Solver::new()
  for clause in clauses {
    solver.add_clause(clause) catch {
      error => fail("add_clause 不应失败：\{error}")
    }
  }
  solver.set_hard_max_learnts(1) catch {
    error => fail("set_hard_max_learnts 不应失败：\{error}")
  }
  let (first, _, _) = solver.solve(budget=200_000) catch {
    error => fail("solve 不应失败：\{error}")
  }
  match first {
    @src.Unknown(reason) => assert_true(reason.contains("学习库硬上限 1"))
    _ => fail("增量 cap=1 应返回 Unknown")
  }
  assert_true(solver.learnt_clause_count() <= 1)
  solver.clear_learnts()
  solver.set_hard_max_learnts(100_000) catch {
    error => fail("set_hard_max_learnts 不应失败：\{error}")
  }
  let (second, _, _) = solver.solve(budget=200_000) catch {
    error => fail("solve 不应失败：\{error}")
  }
  assert_true(second is @src.Unsat)
  // reset 路径：清空公式后重新追加，再用足够的硬上限求解。
  solver.reset()
  solver.set_hard_max_learnts(100_000) catch {
    error => fail("set_hard_max_learnts 不应失败：\{error}")
  }
  for clause in clauses {
    solver.add_clause(clause) catch {
      error => fail("add_clause 不应失败：\{error}")
    }
  }
  let (third, _, _) = solver.solve(budget=200_000) catch {
    error => fail("solve 不应失败：\{error}")
  }
  assert_true(third is @src.Unsat)
}

///|
/// 已积累学习子句后再收紧 cap：下一次冲突前先精简，仍无法降到 cap 以下时
/// 返回 Unknown；存活条数不得因后续学习继续增长，也不得误报 UNSAT。
test "tightening the cap after learning returns Unknown without growth" {
  let clauses = hard_limit_php(7, 6)
  let solver = @src.Solver::new()
  for clause in clauses {
    solver.add_clause(clause) catch {
      error => fail("add_clause 不应失败：\{error}")
    }
  }
  let (warmup, _, _) = solver.solve(budget=50) catch {
    error => fail("solve 不应失败：\{error}")
  }
  assert_true(warmup is @src.Unknown(_))
  let before = solver.learnt_clause_count()
  assert_true(before > 1)
  solver.set_hard_max_learnts(1) catch {
    error => fail("set_hard_max_learnts 不应失败：\{error}")
  }
  let (tight, _, _) = solver.solve(budget=200_000) catch {
    error => fail("solve 不应失败：\{error}")
  }
  assert_true(tight is @src.Unknown(_))
  assert_true(solver.learnt_clause_count() <= before)
  assert_true(solver.learnt_clause_count() <= 1)
}
