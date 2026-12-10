///|
/// 非证明路径的确定性 XOR 组检测与局部 GF(2) 传播。
///
/// 检测只接受“完整奇偶模式”：同一变量集合、每组恰好 2^(k-1) 条宽度为 k 的
/// 原 CNF 子句、每个变量在每条子句中恰出现一次、所有奇偶模式齐全。该模式
/// 与 `xor(variables) = rhs` 等价。
///
/// 传播在普通 CNF 传播到达不动点后按组求值：变量全部赋值时检查奇偶并取
/// 当前赋值下被完全削去的原 CNF 子句作冲突 reason；恰好一个未赋值时推出其
/// 值，并取该变量上成为单元句的原 CNF 子句作 reason。两种 reason 都是原子句
/// 下标，因此可直接进入 1UIP 分析。该实现由 solver.mbt 的
/// `XOR_PROPAGATION_ENABLED` 开关控制，默认关闭。

///|
/// 一次 XOR 传播扫描最多执行的蕴含数；达到上限后交回调用方重跑 CNF 传播。
const XOR_PROPAGATION_BATCH : Int32 = 64

///|
/// 单个 XOR 组的变量数上限。`pattern` 以 `Int32` 保存位模式，只有 bit 0..30
/// 可用正数表示；`k = 31` 时 `1 << (k - 1) = 1 << 30` 不溢出，`k >= 32` 时
/// `1 << (k - 1)` 越过符号位。因此只接受 `2 <= k <= 31`。
const XOR_MAX_VARIABLES : Int32 = 31

///|
/// 完整 XOR 组：`variables` 为升序变量表，`rhs` 为方程右值，`clauses` 保存
/// 构成该组全部奇偶模式的原 CNF 子句下标。
priv struct XorGroup {
  variables : Array[Int32]
  rhs : Int32
  clauses : Array[Int32]
}

///|
/// 局部 GF(2) 传播动作。`conflict` 为真时 `reason` 是当前赋值下被完全削去
/// 的原句；否则 `variable/value` 是蕴含，`reason` 是在该变量上成为单元句的
/// 原句下标。
priv struct XorPropagateResult {
  conflict : Bool
  variable : Int32
  value : Int32
  reason : Int32
}

///|
/// 检测一组同支撑子句是否构成完整 XOR 模式，并推导方程右值。
///
/// 判定条件有三条：
/// 1. 组内每条子句宽度为 k，且每个变量恰出现一次；
/// 2. 不同子句的文字模式互不相同，总数恰为 2^(k-1)；
/// 3. **所有模式的 `popcount % 2` 相同**（同属一个奇偶类）。
///
/// 第 3 条不能省略：仅有数量 2^(k-1) 个模式并不够。反例
/// `(x1∨x2)`、`(x1∨¬x2)` 的模式为 0b11、0b01，数量为 2，但奇偶类混合，
/// 该 CNF 实际等价于 x1，并非 XOR。奇偶类一致后右值由该共同奇偶类唯一确定，
/// 不再依赖容器迭代顺序。
fn xor_group_from_clauses(
  variables : Array[Int32],
  indices : Array[Int32],
  clauses : ClauseStore,
) -> XorGroup? {
  let k = variables.length()
  if k < 2 || k > XOR_MAX_VARIABLES {
    return None
  }
  let bit_of : @hashmap.HashMap[Int32, Int32] = @hashmap.HashMap([])
  let mut i = 0
  while i < k {
    bit_of.set(variables[i], i)
    i += 1
  }
  let patterns : @hashmap.HashMap[Int32, Int32] = @hashmap.HashMap([])
  // 全组共同的奇偶类；-1 表示尚未记录。
  let mut parity_class = -1
  for index in indices {
    let base = clauses.offsets[index]
    let width = clauses.lengths[index]
    if width != k {
      return None
    }
    let used : @hashmap.HashMap[Int32, Bool] = @hashmap.HashMap([])
    let mut pattern = 0
    let mut j = 0
    while j < k {
      let code = clauses.literals[base + j]
      match bit_of.get(code / 2) {
        None => return None
        Some(bit) => {
          if used.contains(bit) {
            return None
          }
          used.set(bit, true)
          if code % 2 == 0 {
            pattern = pattern | (1 << bit)
          }
        }
      }
      j += 1
    }
    if patterns.contains(pattern) {
      return None
    }
    let parity = pattern.popcnt() % 2
    if parity_class == -1 {
      parity_class = parity
    } else if parity_class != parity {
      // 混合奇偶类：这些子句不构成单一 XOR 方程。
      return None
    }
    patterns.set(pattern, index)
  }
  if patterns.length() != 1 << (k - 1) {
    return None
  }
  // 模式 bit 为 1 表示正文字。子句被证伪时正文字取 0、负文字取 1，故
  // 被禁止赋值是模式的逐位取反，其奇偶为 `(k % 2) ^ parity_class`；方程
  // 右值是被禁止奇偶取反。
  let forbidden_parity = (k % 2) ^ parity_class
  Some({ variables, rhs: 1 ^ forbidden_parity, clauses: indices, })
}

///|
/// 求一条子句的变量支撑，排序后用于分组键；重复变量返回空数组。
fn xor_support_of_clause(clauses : ClauseStore, index : Int32) -> Array[Int32] {
  let base = clauses.offsets[index]
  let width = clauses.lengths[index]
  let variables : Array[Int32] = []
  let mut valid = true
  let mut j = 0
  while j < width {
    let variable = clauses.literals[base + j] / 2
    if variable < 1 {
      valid = false
      break
    }
    variables.push(variable)
    j += 1
  }
  if !valid {
    return []
  }
  variables.sort()
  let mut k = 1
  while k < variables.length() {
    if variables[k] == variables[k - 1] {
      return []
    }
    k += 1
  }
  variables
}

///|
/// 支撑的稳定字符串键；组检测与排序都不依赖变量编号上界。
fn xor_support_key(variables : Array[Int32]) -> String {
  let key = StringBuilder()
  for variable in variables {
    key.write_string(variable.to_string())
    key.write_char(',')
  }
  key.to_string()
}

///|
/// 检测原句区中全部完整 XOR 组，按变量支撑稳定排序。
fn detect_xor_groups(clauses : ClauseStore, max_var : Int32) -> Array[XorGroup] {
  if max_var < 1 {
    return []
  }
  let supports : @hashmap.HashMap[String, Array[Int32]] = @hashmap.HashMap([])
  let groups_vars : @hashmap.HashMap[String, Array[Int32]] = @hashmap.HashMap([])
  let mut ci = 0
  while ci < clauses.count {
    let width = clauses.lengths[ci]
    if width >= 2 && width <= XOR_MAX_VARIABLES {
      let variables = xor_support_of_clause(clauses, ci)
      if !variables.is_empty() {
        let key = xor_support_key(variables)
        match supports.get(key) {
          Some(list) => list.push(ci)
          None => {
            supports.set(key, [ci])
            groups_vars.set(key, variables)
          }
        }
      }
    }
    ci += 1
  }
  let keys : Array[String] = []
  for key in supports.keys() {
    keys.push(key)
  }
  keys.sort_by(fn(a, b) { a.compare(b) })
  let groups : Array[XorGroup] = []
  for key in keys {
    let indices = supports.get(key).unwrap()
    if indices.length() < 2 {
      continue
    }
    let variables = groups_vars.get(key).unwrap()
    match xor_group_from_clauses(variables, indices, clauses) {
      Some(group) => groups.push(group)
      None => ()
    }
  }
  groups.sort_by(fn(a, b) {
    let n = if a.variables.length() < b.variables.length() {
      a.variables.length()
    } else {
      b.variables.length()
    }
    let mut i = 0
    while i < n {
      if a.variables[i] < b.variables[i] {
        return -1
      }
      if a.variables[i] > b.variables[i] {
        return 1
      }
      i += 1
    }
    a.variables.length() - b.variables.length()
  })
  groups
}

///|
/// 读取一个文字在当前赋值下的真值：1 真、-1 假、0 未赋值。
fn xor_lit_value(assign : Array[Int32], code : Int32) -> Int32 {
  let value = assign[code / 2 - 1]
  if value == -1 {
    0
  } else if code % 2 == 1 {
    if value == 0 {
      1
    } else {
      -1
    }
  } else if value == 1 {
    1
  } else {
    -1
  }
}

///|
/// 为组内单元传播寻找原句 reason：除目标变量外全部文字必须为假，目标文字
/// 必须断言期望值。完整 XOR 模式下该子句唯一存在；找不到时返回 -1。
fn xor_unit_reason(
  group : XorGroup,
  target : Int32,
  value : Int32,
  clauses : ClauseStore,
  assign : Array[Int32],
) -> Int32 {
  for index in group.clauses {
    let base = clauses.offsets[index]
    let width = clauses.lengths[index]
    let mut target_matches = false
    let mut others_false = true
    let mut j = 0
    while j < width {
      let code = clauses.literals[base + j]
      if code / 2 == target {
        target_matches = (code % 2 == 0) == (value == 1)
      } else if xor_lit_value(assign, code) >= 0 {
        others_false = false
      }
      j += 1
    }
    if target_matches && others_false {
      return index
    }
  }
  -1
}

///|
/// 从组内找当前赋值下被完全削去的原句，作为奇偶冲突 reason。
fn xor_group_conflict_reason(
  group : XorGroup,
  clauses : ClauseStore,
  assign : Array[Int32],
) -> Int32 {
  for index in group.clauses {
    let base = clauses.offsets[index]
    let width = clauses.lengths[index]
    let mut violated = true
    let mut j = 0
    while j < width {
      if xor_lit_value(assign, clauses.literals[base + j]) >= 0 {
        violated = false
        break
      }
      j += 1
    }
    if violated {
      return index
    }
  }
  -1
}

///|
/// 按组做局部 GF(2) 单元传播与冲突检测。变量全部赋值时检查奇偶，恰好一个
/// 未赋值时按方程推出其值；所有 reason 均为原 CNF 子句下标。
fn xor_propagate(
  groups : Array[XorGroup],
  clauses : ClauseStore,
  assign : Array[Int32],
) -> XorPropagateResult? {
  for group in groups {
    let mut parity = 0
    let mut unresolved = 0
    let mut target = 0
    for variable in group.variables {
      let value = assign[variable - 1]
      if value == -1 {
        unresolved += 1
        target = variable
      } else if value == 1 {
        parity = parity ^ 1
      }
    }
    if unresolved == 0 {
      if parity != group.rhs {
        return Some({
          conflict: true,
          variable: 0,
          value: 0,
          reason: xor_group_conflict_reason(group, clauses, assign),
        })
      }
    } else if unresolved == 1 {
      let value = parity ^ group.rhs
      let reason = xor_unit_reason(group, target, value, clauses, assign)
      if reason >= 0 {
        return Some({ conflict: false, variable: target, value, reason, })
      }
    }
  }
  None
}
