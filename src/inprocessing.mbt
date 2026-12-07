///|
/// 搜索期 proof-safe 化简的纯判定辅助函数（打包文字 code 版本）。
///
/// 输入是 `ClauseStore.literals` 中 `[offset, offset + length)` 的子句切片，
/// 不构造 `Literal` 或 `Clause` 中间对象。调用方（`src/solver.mbt`）负责在
/// 决策层 0 遍历学习子句区、保护 locked/protect 子句，并同步压缩打包存储与
/// `lbds`、重映射 watch 与原因下标。
///
/// 所有函数只读输入，顺序只由文字在子句中的出现顺序决定，不使用哈希迭代
/// 顺序，因此同一子句输出的结果可复现。

///|
/// 按首次出现顺序去除重复文字，返回新 code 数组（长度可能为 0）。
/// 同一变量同极性的文字视为重复；相反极性不在这里消除（由
/// `ip_is_tautology_codes` 判定整句重言）。
fn ip_dedup_codes(
  literals : Array[Int32],
  offset : Int32,
  length : Int32,
) -> Array[Int32] {
  let seen : @hashmap.HashMap[Int32, Bool] = @hashmap.HashMap([])
  let output : Array[Int32] = []
  let mut i = 0
  while i < length {
    let code = literals[offset + i]
    if !seen.contains(code) {
      seen.set(code, true)
      output.push(code)
    }
    i += 1
  }
  output
}

///|
/// 子句是否为重言式：同一变量同时以正、负极性出现。
fn ip_is_tautology_codes(
  literals : Array[Int32],
  offset : Int32,
  length : Int32,
) -> Bool {
  let seen : @hashmap.HashMap[Int32, Bool] = @hashmap.HashMap([])
  let mut i = 0
  while i < length {
    let code = literals[offset + i]
    if seen.contains(code ^ 1) {
      return true
    }
    seen.set(code, true)
    i += 1
  }
  false
}

///|
/// 子句是否被当前根层赋值为真的文字满足。
///
/// 只接受 `levels[v] == 0` 且 `assign[v]` 使文字为真的情况；未赋值或非根层
/// 赋值都不算。调用方必须保证当前处于决策层 0，且根层赋值不会再被撤销。
fn ip_root_satisfied_codes(
  literals : Array[Int32],
  offset : Int32,
  length : Int32,
  assign : Array[Int32],
  levels : Array[Int32],
) -> Bool {
  let mut i = 0
  while i < length {
    let code = literals[offset + i]
    i += 1
    let index = code / 2 - 1
    if index < 0 || index >= assign.length() || index >= levels.length() {
      continue
    }
    if levels[index] != 0 {
      continue
    }
    let value = assign[index]
    let is_true = if code % 2 == 1 { value == 0 } else { value == 1 }
    if is_true {
      return true
    }
  }
  false
}
