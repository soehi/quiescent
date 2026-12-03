///|
/// 搜索期 proof-safe 化简的纯判定辅助函数。
///
/// 这里只包含不依赖搜索状态布局的确定性判定：学习子句文字去重、重言式
/// 检测，以及“子句是否被根层真值文字满足”。调用方（`src/solver.mbt`）负责
/// 在决策层 0 遍历学习子句区、保护 locked/protect 子句，并同步压缩
/// `clauses`/`lbds`、重映射 watch 与原因下标。
///
/// 所有函数只读输入，顺序只由文字在子句中的出现顺序决定，不使用哈希迭代
/// 顺序，因此同一子句输出的结果可复现。

///|
/// 按首次出现顺序去除重复文字，返回新数组。同一变量同极性的文字视为重复；
/// 相反极性不在这里消除（由 `ip_is_tautology` 判定整句重言）。
fn ip_dedup_literals(literals : Array[Literal]) -> Array[Literal] {
  let seen : @hashmap.HashMap[Int32, Bool] = @hashmap.HashMap([])
  let output : Array[Literal] = []
  for lit in literals {
    let code = lit_code(lit)
    if !seen.contains(code) {
      seen.set(code, true)
      output.push(lit)
    }
  }
  output
}

///|
/// 子句是否为重言式：同一变量同时以正、负极性出现。
fn ip_is_tautology(literals : Array[Literal]) -> Bool {
  let seen : @hashmap.HashMap[Int32, Bool] = @hashmap.HashMap([])
  for lit in literals {
    if seen.contains(lit_code(negate_lit(lit))) {
      return true
    }
    seen.set(lit_code(lit), true)
  }
  false
}

///|
/// 子句是否被当前根层赋值为真的文字满足。
///
/// 只接受 `levels[v] == 0` 且 `assign[v]` 使文字为真的情况；未赋值或非根层
/// 赋值都不算。调用方必须保证当前处于决策层 0，且根层赋值不会再被撤销。
fn ip_root_satisfied(
  literals : Array[Literal],
  assign : Array[Int32],
  levels : Array[Int32],
) -> Bool {
  for lit in literals {
    let index = lit.variable - 1
    if index < 0 || index >= assign.length() || index >= levels.length() {
      continue
    }
    if levels[index] != 0 {
      continue
    }
    let value = assign[index]
    let is_true = if lit.negated { value == 0 } else { value == 1 }
    if is_true {
      return true
    }
  }
  false
}
