///|
/// 电路型预解的黑盒回归测试。
///
/// 预解只在 `solve_without_proof` 内部触发，失败时静默回退到局部搜索/CDCL，
/// 因此这里通过公开求解接口断言两件事：可解电路能得到通过逐条校验的模型；
/// 不满足电路形态的实例仍然得到正确的 UNSAT 结论（错误的结构一旦被误判为
/// 可解，就会在这里暴露）。

///|
test "circuit: xor groups plus gate layer is solved" {
  // 5 = 1 xor 2、6 = 3 xor 4，7 = 5 & 6，并强制 7 为真。
  let clauses = @src.parse_dimacs(
    "p cnf 7 12\n-1 2 5 0\n1 -2 5 0\n1 2 -5 0\n-1 -2 -5 0\n-3 4 6 0\n3 -4 6 0\n3 4 -6 0\n-3 -4 -6 0\n-7 5 0\n-7 6 0\n7 -5 -6 0\n7 0\n",
  )
  let (result, stats) = @src.solve_without_proof(clauses, budget=100000)
  match result {
    @src.Sat(model) => {
      assert_true(@src.satisfies(clauses, model))
      assert_eq(stats.conflicts, 0)
      assert_eq(stats.decisions, 0)
    }
    @src.Unsat => fail("电路型实例不应被判为 UNSAT")
    @src.Unknown(_) => fail("电路型实例应在预解阶段解出")
  }
}

///|
test "circuit: non-circuit formula falls back to cdcl" {
  // 3 变量全枚举矛盾：8 条子句覆盖全部赋值，不含完整 XOR 组。
  let clauses = @src.parse_dimacs(
    "p cnf 3 8\n1 2 3 0\n1 2 -3 0\n1 -2 3 0\n1 -2 -3 0\n-1 2 3 0\n-1 2 -3 0\n-1 -2 3 0\n-1 -2 -3 0\n",
  )
  let (result, _) = @src.solve_without_proof(clauses, budget=100000)
  match result {
    @src.Unsat => ()
    @src.Sat(model) =>
      fail(
        "非电路型矛盾实例被误报为 SAT：\{@src.satisfies(clauses, model)}",
      )
    @src.Unknown(_) =>
      fail("非电路型矛盾实例应在预算内判为 UNSAT")
  }
}

///|
test "circuit: more than 28 free variables falls back" {
  // 30 个独立二变量 XOR 组 → 30 个自由变量，超过位并行枚举上限；
  // 另加一对矛盾 unit 子句，回退路径必须给出 UNSAT。
  let text = StringBuilder()
  text.write_string("p cnf 61 62\n")
  let mut index = 1
  while index <= 30 {
    let next = index + 30
    text.write_string("\{index} \{next} 0\n")
    text.write_string("-\{index} -\{next} 0\n")
    index += 1
  }
  text.write_string("61 0\n-61 0\n")
  let clauses = @src.parse_dimacs(text.to_string())
  let (result, _) = @src.solve_without_proof(clauses, budget=100000)
  match result {
    @src.Unsat => ()
    @src.Sat(_) =>
      fail("超过自由变量上限的矛盾实例被误报为 SAT")
    @src.Unknown(_) =>
      fail("超过自由变量上限的矛盾实例应在预算内判为 UNSAT")
  }
}

///|
test "circuit: ambiguous gate definition falls back" {
  // 变量 3 的两个局部子句在 1 上无法唯一确定 3 的取值（同一组取值下两种
  // 极性都可满足），门解码必须放弃；另加矛盾 unit 子句验证回退结论。
  let clauses = @src.parse_dimacs(
    "p cnf 4 6\n1 2 0\n-1 -2 0\n-3 1 0\n3 1 0\n4 0\n-4 0\n",
  )
  let (result, _) = @src.solve_without_proof(clauses, budget=100000)
  match result {
    @src.Unsat => ()
    @src.Sat(_) => fail("门定义不唯一的矛盾实例被误报为 SAT")
    @src.Unknown(_) =>
      fail("门定义不唯一的矛盾实例应在预算内判为 UNSAT")
  }
}
