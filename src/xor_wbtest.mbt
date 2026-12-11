///|
/// XOR 组检测/传播的白盒测试：直接调用包内私有检测函数，覆盖奇偶类一致性与
/// Int32 位宽边界。文字用编码表示：正文字 `2 * 变量`，负文字 `2 * 变量 + 1`。

///|
fn xor_test_store(codes : Array[Array[Int32]]) -> ClauseStore {
  let clauses : Array[Clause] = []
  for clause in codes {
    let literals : Array[Literal] = []
    for code in clause {
      literals.push(literal(code / 2, negated=code % 2 == 1))
    }
    clauses.push(make_clause(literals))
  }
  ClauseStore::from_clauses(clauses)
}

///|
test "xor detection rejects a mixed parity class" {
  // (x1∨x2) 模式 0b11（偶），(x1∨¬x2) 模式 0b01（奇）：数量为 2 但奇偶类
  // 混合，整组只等价于 x1，不是 XOR。
  let store = xor_test_store([[2, 4], [2, 5]])
  let result = xor_group_from_clauses([1, 2], [0, 1], store)
  assert_true(result is None)
}

///|
test "xor detection rejects an incomplete parity class" {
  // 只有一条子句，模式数 1 != 2^(2-1)。
  let store = xor_test_store([[2, 4]])
  let result = xor_group_from_clauses([1, 2], [0], store)
  assert_true(result is None)
}

///|
test "xor detection accepts a complete even parity class" {
  // (x1∨x2) 与 (¬x1∨¬x2) 模式 0b11/0b00 均为偶，等价于 x1 ⊕ x2 = 1。
  let store = xor_test_store([[2, 4], [3, 5]])
  let group = xor_group_from_clauses([1, 2], [0, 1], store)
  assert_true(group is Some(g) && g.rhs == 1)
}

///|
test "xor detection accepts a complete odd parity class" {
  // (x1∨¬x2) 与 (¬x1∨x2) 模式 0b01/0b10 均为奇，等价于 x1 ⊕ x2 = 0。
  let store = xor_test_store([[2, 5], [3, 4]])
  let group = xor_group_from_clauses([1, 2], [0, 1], store)
  assert_true(group is Some(g) && g.rhs == 0)
}

///|
test "xor detection accepts a complete three variable parity class" {
  // 四条子句覆盖 x1⊕x2⊕x3 = 0 的全部证伪赋值（奇校验赋值）。
  let store = xor_test_store([[2, 4, 7], [2, 5, 6], [3, 4, 6], [3, 5, 7]])
  let group = xor_group_from_clauses([1, 2, 3], [0, 1, 2, 3], store)
  assert_true(group is Some(g) && g.rhs == 0)
}

///|
test "xor detection rejects a single variable" {
  // k = 1 不满足 k >= 2。
  let store = xor_test_store([[2]])
  let result = xor_group_from_clauses([1], [0], store)
  assert_true(result is None)
}

///|
test "xor detection rejects a width beyond Int32 pattern range" {
  // k = 32 时 `1 << (k - 1)` 会越过 Int32 符号位，必须在进入位运算前拒绝。
  let variables : Array[Int32] = []
  let clause : Array[Int32] = []
  let mut variable = 1
  while variable <= 32 {
    variables.push(variable)
    clause.push(variable * 2)
    variable += 1
  }
  let store = xor_test_store([clause])
  let result = xor_group_from_clauses(variables, [0], store)
  assert_true(result is None)
}

///|
test "xor detection skips over-wide clauses without overflow" {
  // detect_xor_groups 对宽度 > 31 的子句直接跳过，不进入 `1 << (k - 1)`。
  let variables : Array[Int32] = []
  let clause : Array[Int32] = []
  let mut variable = 1
  while variable <= 32 {
    variables.push(variable)
    clause.push(variable * 2)
    variable += 1
  }
  let store = xor_test_store([clause, clause.map(fn(code) { code + 1 })])
  let groups = detect_xor_groups(store, 32)
  assert_eq(groups.length(), 0)
}

///|
test "detect groups ignores mixed parity supports" {
  let store = xor_test_store([[2, 4], [2, 5]])
  let groups = detect_xor_groups(store, 2)
  assert_eq(groups.length(), 0)
}

///|
test "detect groups finds a complete parity class" {
  let store = xor_test_store([[2, 4], [3, 5]])
  let groups = detect_xor_groups(store, 2)
  assert_eq(groups.length(), 1)
  assert_eq(groups[0].rhs, 1)
  assert_eq(groups[0].variables.length(), 2)
}

///|
fn gauss_test_group(variables : Array[Int32], rhs : Int32) -> XorGroup {
  { variables, rhs, clauses: [], }
}

///|
fn gauss_test_row_unit(matrix : GaussMatrix) -> (Int32, Int32)? {
  let mut i = 0
  while i < matrix.row_count {
    let variable = gauss_mask_single(matrix.row_active[i])
    if variable != 0 {
      return Some((variable, matrix.row_rhs[i]))
    }
    i += 1
  }
  None
}

///|
test "gauss rebuild derives a unit and a falsified explanation" {
  let groups : Array[XorGroup] = [gauss_test_group([1, 2, 3], 1)]
  let matrix = gauss_build(groups, 3)
  let assign = Array::make(3, -1)
  assign[0] = 1
  assign[1] = 0
  matrix.rebuild(assign)
  let unit = gauss_test_row_unit(matrix)
  match unit {
    Some((variable, rhs)) => {
      assert_eq(variable, 3)
      assert_eq(rhs, 0)
    }
    None => fail("expected Gauss unit x3 = 0")
  }
  // 解释子句：目标 ¬3，加上快照内已赋值变量取反（¬1、x2）。
  let mut row_index = 0
  while gauss_mask_single(matrix.row_active[row_index]) != 3 {
    row_index += 1
  }
  let literals = matrix.explanation(row_index, 3, 0, assign)
  inspect(literals.length(), content="3")
  inspect(literals[0].variable, content="3")
  inspect(literals[0].negated, content="true")
  inspect(literals[1].variable, content="1")
  inspect(literals[1].negated, content="true")
  inspect(literals[2].variable, content="2")
  inspect(literals[2].negated, content="false")
}

///|
test "gauss rebuild detects an inconsistent row with falsified explanation" {
  let groups : Array[XorGroup] = [gauss_test_group([1, 2, 3], 1)]
  let matrix = gauss_build(groups, 3)
  let assign = Array::make(3, -1)
  assign[0] = 1
  assign[1] = 0
  assign[2] = 1
  matrix.rebuild(assign)
  inspect(matrix.conflict_row >= 0, content="true")
  let literals = matrix.explanation(matrix.conflict_row, 0, 0, assign)
  inspect(literals.length(), content="3")
  // 冲突子句在当前赋值下全部为假。
  for lit in literals {
    let value = assign[lit.variable - 1]
    let literal_true = if lit.negated { value == 0 } else { value == 1 }
    inspect(literal_true, content="false")
  }
}

///|
test "gauss rebuild needs a second pass to derive the target unit" {
  // {2,3}=1、{1,3}=0。全未赋值时首次重建得到 x1⊕x3=0 与 x1⊕x2=1，无任何
  // 单元。赋 x1=0 后第二次重建：{1,3}=0 代入 x1 后只剩 x3，与 {2,3}=1 消元
  // 得 {2}=1，再反向消去旧行的 x2 才得到目标单元 x3=0——该单元只依赖第二次
  // 重建的反向 phase，首次重建必须没有它。
  let groups : Array[XorGroup] = [
    gauss_test_group([2, 3], 1),
    gauss_test_group([1, 3], 0),
  ]
  let matrix = gauss_build(groups, 3)
  let assign = Array::make(3, -1)
  matrix.rebuild(assign)
  assert_true(gauss_test_row_unit(matrix) is None)
  assign[0] = 0
  matrix.rebuild(assign)
  let unit = gauss_test_row_unit(matrix)
  match unit {
    Some((variable, rhs)) => {
      assert_eq(variable, 3)
      assert_eq(rhs, 0)
    }
    None => fail("expected Gauss unit x3 = 0")
  }
  // 目标单元的解释子句为 (¬3 ∨ x1)：x1=0 时推出 x3=0，且是原方程组的推论。
  let mut row_index = 0
  while gauss_mask_single(matrix.row_active[row_index]) != 3 {
    row_index += 1
  }
  let literals = matrix.explanation(row_index, 3, 0, assign)
  inspect(literals.length(), content="2")
  inspect(literals[0].variable, content="3")
  inspect(literals[0].negated, content="true")
  inspect(literals[1].variable, content="1")
  inspect(literals[1].negated, content="false")
}

///|
test "gauss rebuild backward phase reduces three rows to units" {
  // {2,5}=0、{2,3}=0、{2,3,5}=1。第三行正向消元后剩 {2}=1，但其主元 2 仍在
  // 前两行中；只有反向 phase 把 {2} 消回旧行，才得到 x5=1、x3=1 两个单元。
  // 不做反向时仅 x2 是单元，故该测试能区分“正向正确但反向缺失”。
  let groups : Array[XorGroup] = [
    gauss_test_group([2, 5], 0),
    gauss_test_group([2, 3], 0),
    gauss_test_group([2, 3, 5], 1),
  ]
  let matrix = gauss_build(groups, 5)
  let assign = Array::make(5, -1)
  matrix.rebuild(assign)
  let mut seen_two = false
  let mut seen_three = false
  let mut seen_five = false
  let mut i = 0
  while i < matrix.row_count {
    let variable = gauss_mask_single(matrix.row_active[i])
    if variable == 2 {
      seen_two = matrix.row_rhs[i] == 1
    }
    if variable == 3 {
      seen_three = matrix.row_rhs[i] == 1
    }
    if variable == 5 {
      seen_five = matrix.row_rhs[i] == 1
    }
    i += 1
  }
  inspect(seen_two, content="true")
  inspect(seen_three, content="true")
  inspect(seen_five, content="true")
}

///|
test "explanation dedup key separates pivot, target and literals" {
  let lits = [literal(3), literal(1, negated=true)]
  let key = gauss_explanation_key(3, 3, lits)
  inspect(key == gauss_explanation_key(3, 3, lits), content="true")
  inspect(key == gauss_explanation_key(4, 3, lits), content="false")
  inspect(key == gauss_explanation_key(3, 2, lits), content="false")
  inspect(key == gauss_explanation_key(3, 3, [literal(3)]), content="false")
}

///|
test "clause match rejects stale or different clauses" {
  let store = xor_test_store([[2, 4]])
  inspect(
    gauss_clause_matches(store, 0, [literal(1), literal(2)]),
    content="true",
  )
  inspect(gauss_clause_matches(store, 0, [literal(1)]), content="false")
  inspect(
    gauss_clause_matches(store, 1, [literal(1), literal(2)]),
    content="false",
  )
}
