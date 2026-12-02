///|
/// 递归子句最小化（MiniSat ccmin_mode=2）的黑盒回归测试。
/// 只通过公开 API 观察 DRUP 学习子句，不依赖内部函数。

///|
/// 构造 PHP(pigeons, holes)，变量编号与 DIMACS 基准一致：
/// var(p, h) = p * holes + h + 1。与 `deadline_test.mbt` 的同名编码独立，
/// 保持本文件自包含。
fn minimize_php_clauses(pigeons : Int32, holes : Int32) -> Array[@src.Clause] {
  let clauses : Array[@src.Clause] = []
  for pigeon in 0..<pigeons {
    let clause : Array[@src.Literal] = []
    for hole in 0..<holes {
      clause.push(@src.literal(pigeon * holes + hole + 1))
    }
    clauses.push(@src.make_clause(clause))
  }
  for hole in 0..<holes {
    for pigeon in 0..<pigeons {
      for other in (pigeon + 1)..<pigeons {
        clauses.push(
          @src.make_clause([
            @src.literal(pigeon * holes + hole + 1, negated=true),
            @src.literal(other * holes + hole + 1, negated=true),
          ]),
        )
      }
    }
  }
  clauses
}

///|
test "recursive minimization removes an implied learnt literal" {
  let clauses = minimize_php_clauses(6, 5)
  let lines : Array[String] = []
  let emit : (String) -> Unit raise = line => lines.push(line)
  let (result, stats) = @src.solve_with_drup(clauses, emit~)
  assert_true(result is @src.Unsat)
  // 最后一次根层冲突直接导出空子句，不再产生学习子句。
  assert_eq(stats.learnt_clauses, stats.conflicts - 1)
  // PHP(6,5) 在 500 次冲突前结束，学习库没有删除事件，每行都是新增子句。
  assert_eq(stats.deleted_clauses, 0)
  assert_true(lines.length() > 6)
  // 第 7 条学习子句：未最小化时为 11 个文字，ccmin_mode=2 删除被其余
  // 学习文字蕴含的变量 15 后剩下 10 个文字。
  assert_eq(lines[6], "19 10 22 16 17 11 12 6 7 21 0\n")
}

///|
test "minimization keeps learned clauses and statistics deterministic" {
  let clauses = minimize_php_clauses(5, 4)
  let first : Array[String] = []
  let second : Array[String] = []
  let (first_result, first_stats) = @src.solve_with_drup(clauses, emit=line => {
    first.push(line)
  })
  let (second_result, second_stats) = @src.solve_with_drup(clauses, emit=line => {
    second.push(line)
  })
  assert_true(first_result is @src.Unsat && second_result is @src.Unsat)
  assert_eq(first_stats.conflicts, second_stats.conflicts)
  assert_eq(first_stats.learnt_clauses, second_stats.learnt_clauses)
  assert_eq(first_stats.restarts, second_stats.restarts)
  assert_eq(first, second)
}

///|
test "minimization preserves satisfiable models" {
  let clauses = minimize_php_clauses(4, 4)
  let (result, _, _) = @src.solve(clauses)
  match result {
    @src.Sat(model) => assert_true(@src.satisfies(clauses, model))
    _ => fail("PHP(4,4) 应当可满足")
  }
}
