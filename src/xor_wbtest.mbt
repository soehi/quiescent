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
