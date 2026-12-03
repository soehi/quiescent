///|
/// PERF-05 黑盒测试：搜索期 proof-safe inprocessing 的默认关闭契约、
/// 结论一致性、SAT 模型有效性与增量/DRUP 兼容性。

///|
/// 生成标准 PHP(pigeons=holes+1, holes) 公式：每只鸽子至少一个洞，
/// 每个洞至多一只鸽子。变量编号 `p * holes + h + 1`。
fn ip_php_dimacs(holes : Int32) -> String {
  let pigeons = holes + 1
  let variables = pigeons * holes
  let mut clause_count = pigeons
  for _h in 0..<holes {
    clause_count += pigeons * (pigeons - 1) / 2
  }
  let output = StringBuilder()
  output.write_string("p cnf \{variables} \{clause_count}\n")
  for p in 0..<pigeons {
    for h in 0..<holes {
      output.write_string((p * holes + h + 1).to_string())
      output.write_char(' ')
    }
    output.write_string("0\n")
  }
  for h in 0..<holes {
    for p1 in 0..<pigeons {
      for p2 in (p1 + 1)..<pigeons {
        output.write_string("-\{(p1 * holes + h + 1)} ")
        output.write_string("-\{(p2 * holes + h + 1)} 0\n")
      }
    }
  }
  output.to_string()
}

///|
fn ip_formula_sat() -> Array[@src.Clause] raise {
  @src.parse_dimacs("p cnf 2 3\n1 2 0\n-1 2 0\n-2 -1 0\n")
}

///|
test "inprocessing default and enabled agree on php_7_6 and sat formula" {
  let php = @src.parse_dimacs(ip_php_dimacs(6))
  let (default_php, _, _) = @src.solve(php)
  let (enabled_php, _, _) = @src.solve(php, inprocessing=true)
  assert_true(default_php is @src.Unsat)
  assert_true(enabled_php is @src.Unsat)
  let sat = ip_formula_sat()
  let (default_sat, _, _) = @src.solve(sat)
  let (enabled_sat, _, _) = @src.solve(sat, inprocessing=true)
  assert_true(default_sat is @src.Sat(_))
  assert_true(enabled_sat is @src.Sat(_))
}

///|
test "inprocessing enabled SAT model satisfies the original formula" {
  let sat = ip_formula_sat()
  let (result, _) = @src.solve_without_proof(sat, inprocessing=true)
  match result {
    @src.Sat(model) => assert_true(@src.satisfies(sat, model))
    @src.Unsat => fail("SAT 公式不应返回 UNSAT")
    @src.Unknown(reason) => fail("SAT 公式不应返回 UNKNOWN：\{reason}")
  }
}

///|
test "inprocessing enabled php_7_6 DRUP is non-empty and ends with empty clause" {
  let php = @src.parse_dimacs(ip_php_dimacs(6))
  let lines : Array[String] = []
  let emit : (String) -> Unit raise = line => lines.push(line)
  let (result, _) = @src.solve_with_drup(php, emit~, inprocessing=true)
  assert_true(result is @src.Unsat)
  assert_true(!lines.is_empty())
  assert_true(lines.last() == Some("0\n"))
}

///|
test "inprocessing incremental add-solve-add-solve keeps conclusions" {
  let solver = @src.new_solver()
  let php = @src.parse_dimacs(ip_php_dimacs(6))
  for clause in php {
    solver.add_clause(clause) catch {
      error => fail("add_clause 失败：\{error}")
    }
  }
  solver.set_inprocessing(true) catch {
    error => fail("set_inprocessing 失败：\{error}")
  }
  let (first, _, _) = solver.solve() catch {
    error => fail("首次增量求解失败：\{error}")
  }
  assert_true(first is @src.Unsat)
  solver.add_clause(@src.make_clause([@src.literal(1)])) catch {
    error => fail("UNSAT 后追加子句失败：\{error}")
  }
  let (second, _, _) = solver.solve() catch {
    error => fail("第二次增量求解失败：\{error}")
  }
  assert_true(second is @src.Unsat)
  assert_true(solver.is_known_unsat())
}

///|
test "inprocessing enabled assumptions remain satisfiable" {
  let sat = ip_formula_sat()
  let assumptions = [@src.literal(1, negated=true), @src.literal(2)]
  let (result, _, _, _) = @src.solve_with_assumptions(
    sat,
    assumptions,
    inprocessing=true,
  )
  match result {
    @src.Sat(model) => {
      assert_true(@src.satisfies(sat, model))
      for assumption in assumptions {
        assert_eq(model[assumption.variable - 1], assumption)
      }
    }
    @src.Unsat => fail("假设集合应可满足")
    @src.Unknown(reason) => fail("假设求解不应返回 UNKNOWN：\{reason}")
  }
}

///|
test "inprocessing incremental deletes learnt clauses after add-solve" {
  // PHP(8,7) 冲突数超过 1000，能真正触发搜索期化简。
  let solver = @src.new_solver()
  for clause in @src.parse_dimacs(ip_php_dimacs(7)) {
    solver.add_clause(clause) catch {
      error => fail("add_clause 失败：\{error}")
    }
  }
  solver.set_inprocessing(true) catch {
    error => fail("set_inprocessing 失败：\{error}")
  }
  let (result, stats, _) = solver.solve(budget=200_000) catch {
    error => fail("增量求解失败：\{error}")
  }
  assert_true(result is @src.Unsat)
  assert_true(stats.deleted_clauses > 0)
  assert_true(solver.is_known_unsat())
}

///|
test "inprocessing default and explicit false have identical statistics" {
  let php = @src.parse_dimacs(ip_php_dimacs(6))
  let (default_php, default_stats, _) = @src.solve(php)
  let (false_php, false_stats, _) = @src.solve(php, inprocessing=false)
  assert_eq(default_php, false_php)
  assert_eq(default_stats, false_stats)
  let sat = ip_formula_sat()
  let (default_sat, default_sat_stats) = @src.solve_without_proof(sat)
  let (false_sat, false_sat_stats) = @src.solve_without_proof(
    sat,
    inprocessing=false,
  )
  assert_eq(default_sat, false_sat)
  assert_eq(default_sat_stats, false_sat_stats)
}
