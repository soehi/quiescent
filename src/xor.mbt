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
///
/// N18：只扫描 `[0, first_learnt)` 的原句区，避免学习子句被误判为 XOR 方程；
/// 入口断言调用点尚未追加学习子句（矩阵只在搜索开始时建立，此不变量应始终成立）。
/// 省略 `first_learnt` 时扫描全部子句，供白盒测试与旧调用保持兼容。
fn detect_xor_groups(
  clauses : ClauseStore,
  max_var : Int32,
  first_learnt~ : Int32 = -1,
) -> Array[XorGroup] {
  let limit = if first_learnt < 0 { clauses.count } else { first_learnt }
  debug_assert(fn() { clauses.count == limit })
  if max_var < 1 {
    return []
  }
  let supports : @hashmap.HashMap[String, Array[Int32]] = @hashmap.HashMap([])
  let groups_vars : @hashmap.HashMap[String, Array[Int32]] = @hashmap.HashMap([])
  let mut ci = 0
  while ci < limit {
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

// ---------------------------------------------------------------------------
// XOR/Gauss 消元与解释学习
// ---------------------------------------------------------------------------
//
// N17 在 CDCL 搜索内把检测到的完整 XOR 组作为 GF(2) 线性方程组：每行以
// 变量位集（UInt64 数组）表示。每次矩阵支撑内出现新的赋值时，用当前赋值
// 代入原方程（已赋值变量吸收进右值并从行中消去），再对剩余未赋值变量做一次
// 确定性 Gauss-Jordan 消元（重建）。消元能跨方程消去自由变量：
//   * 行内只剩一个未赋值变量 → 单元蕴含；
//   * 行内没有未赋值变量且右值为 1 → 矛盾。
//
// 解释子句：每行保存完整的变量位集（消元时与原方程一样做对称差），因此行
// 是若干原 XOR 方程的 GF(2) 和，仍是原 CNF 的逻辑推论。取行支撑内重建
// 快照时已赋值变量的相反文字，加上（单变量推导时的）目标文字，即得一条在
// 当前赋值下除目标外全假、且被原公式蕴含的子句。该子句作为学习子句加入子句库并用作
// reason（单元推导）或冲突子句（矛盾），进入常规 1UIP 分析。仅非证明路径
// 启用；无 XOR 组时不建矩阵。

///|
/// 确定性 GF(2) 矩阵。`eq_full/eq_rhs` 是原方程的完整位集与右值；
/// `row_full/row_active/row_rhs/row_pivot` 是每次重建输出的既约阶梯行，
/// 其中 `row_active` 只含当前未赋值变量，`row_full` 保留全部变量用于解释。
/// `pivot_row/presence` 是重建期的“主元 → 行”“变量 → 含该变量的行”索引，
/// 使消元只触碰相关行。
/// `last_rebuild_conflict/rebuild_trail` 记录上次重建的冲突数与 trail 长度，
/// 供 N18 的批量重建调度判断；`explanations` 按 (pivot,target,文字) 去重。
priv struct GaussMatrix {
  words : Int32
  row_words : Int32
  max_var : Int32
  eq_full : Array[Array[UInt64]]
  eq_rhs : Array[Int32]
  row_full : Array[Array[UInt64]]
  row_active : Array[Array[UInt64]]
  row_rhs : Array[Int32]
  row_pivot : Array[Int32]
  mut row_count : Int32
  pivot_row : Array[Int32]
  presence_index : Array[Int32]
  presence : Array[Array[UInt64]]
  tracked : Array[Int32]
  pivot : Array[Bool]
  free_vars : Array[Int32]
  mut free_count : Int32
  mut conflict_row : Int32
  mut inconsistent : Bool
  /// N18：上次重建时的冲突计数与 trail 长度。批量重建按冲突间隔触发，
  /// 回溯使 trail 变短时强制重建（快照里的已赋值变量必须仍然赋值）。
  mut last_rebuild_conflict : Int32
  mut last_rebuild_epoch : Int32
  /// N18 解释去重：(pivot, target, 解释文字) → 子句下标。
  explanations : @hashmap.HashMap[String, Int32]
}

///|
fn gauss_trailing_zeros(x : UInt64) -> Int32 {
  let mut n = x
  let mut count = 0
  while (n & 1UL) == 0UL {
    n = n >> 1
    count += 1
  }
  count
}

///|
fn gauss_mask_set(mask : Array[UInt64], variable : Int32) -> Unit {
  let index = variable - 1
  mask[index / 64] = mask[index / 64] | (1UL << (index % 64).to_int())
}

///|
fn gauss_mask_has(mask : Array[UInt64], variable : Int32) -> Bool {
  let index = variable - 1
  ((mask[index / 64] >> (index % 64).to_int()) & 1UL) == 1UL
}

///|
fn gauss_mask_clear(mask : Array[UInt64], variable : Int32) -> Unit {
  let index = variable - 1
  mask[index / 64] = mask[index / 64] ^ (1UL << (index % 64).to_int())
}

///|
fn gauss_mask_copy(target : Array[UInt64], other : Array[UInt64]) -> Unit {
  let mut i = 0
  while i < target.length() {
    target[i] = other[i]
    i += 1
  }
}

///|
fn gauss_mask_xor(target : Array[UInt64], other : Array[UInt64]) -> Unit {
  let mut i = 0
  while i < target.length() {
    target[i] = target[i] ^ other[i]
    i += 1
  }
}

///|
fn gauss_mask_empty(mask : Array[UInt64]) -> Bool {
  let mut i = 0
  while i < mask.length() {
    if mask[i] != 0UL {
      return false
    }
    i += 1
  }
  true
}

///|
/// 位集中恰有一个变量时返回该变量，否则返回 0。
fn gauss_mask_single(mask : Array[UInt64]) -> Int32 {
  let mut found = 0
  let mut i = 0
  while i < mask.length() {
    let word = mask[i]
    if word != 0UL {
      if found != 0 || (word & (word - 1UL)) != 0UL {
        return 0
      }
      found = i * 64 + gauss_trailing_zeros(word) + 1
    }
    i += 1
  }
  found
}

///|
/// 位集中编号最大的变量；空位集返回 0。
fn gauss_highest_variable(mask : Array[UInt64]) -> Int32 {
  let mut i = mask.length() - 1
  while i >= 0 {
    let word = mask[i]
    if word != 0UL {
      let mut bit = 63
      while ((word >> bit) & 1UL) == 0UL {
        bit -= 1
      }
      return i * 64 + bit + 1
    }
    i -= 1
  }
  0
}

///|
/// 由检测到的 XOR 组建立 GF(2) 矩阵骨架（不做消元）。消元在每次矩阵支撑
/// 内出现新赋值时由 `GaussMatrix::rebuild` 按当前赋值执行。
fn gauss_build(groups : Array[XorGroup], max_var : Int32) -> GaussMatrix {
  let words = (max_var + 63) / 64
  let eq_full : Array[Array[UInt64]] = []
  let eq_rhs : Array[Int32] = []
  for group in groups {
    let mask : Array[UInt64] = Array::make(words, 0UL)
    for variable in group.variables {
      gauss_mask_set(mask, variable)
    }
    eq_full.push(mask)
    eq_rhs.push(group.rhs)
  }
  let equation_count = eq_full.length()
  let row_words = (equation_count + 63) / 64
  let row_full : Array[Array[UInt64]] = []
  let row_active : Array[Array[UInt64]] = []
  let row_rhs : Array[Int32] = Array::make(equation_count, 0)
  let row_pivot : Array[Int32] = Array::make(equation_count, 0)
  let mut index = 0
  while index < equation_count {
    row_full.push(Array::make(words, 0UL))
    row_active.push(Array::make(words, 0UL))
    index += 1
  }
  let counts = Array::make(max_var + 1, 0)
  for mask in eq_full {
    let mut wi = 0
    while wi < words {
      let mut word = mask[wi]
      while word != 0UL {
        let variable = wi * 64 + gauss_trailing_zeros(word) + 1
        counts[variable] = counts[variable] + 1
        word = word & (word - 1UL)
      }
      wi += 1
    }
  }
  let tracked : Array[Int32] = []
  let presence_index = Array::make(max_var + 1, -1)
  let mut variable = 1
  while variable <= max_var {
    if counts[variable] > 0 {
      presence_index[variable] = tracked.length()
      tracked.push(variable)
    }
    variable += 1
  }
  let presence : Array[Array[UInt64]] = []
  let mut pidx = 0
  while pidx < tracked.length() {
    presence.push(Array::make(row_words, 0UL))
    pidx += 1
  }
  let pivot_row = Array::make(max_var + 1, -1)
  let free_vars = Array::make(tracked.length(), 0)
  {
    words,
    row_words,
    max_var,
    eq_full,
    eq_rhs,
    row_full,
    row_active,
    row_rhs,
    row_pivot,
    row_count: 0,
    pivot_row,
    presence_index,
    presence,
    tracked,
    pivot: Array::make(max_var, false),
    free_vars,
    free_count: 0,
    conflict_row: -1,
    inconsistent: false,
    last_rebuild_conflict: -1,
    last_rebuild_epoch: -1,
    explanations: @hashmap.HashMap([]),
  }
}

///|
/// 按变量升序返回第一个尚未赋值的自由变量；无自由变量时返回 0。
fn GaussMatrix::first_free_unassigned(
  self : GaussMatrix,
  assign : Array[Int32],
) -> Int32 {
  let mut i = self.free_count - 1
  while i >= 0 {
    let variable = self.free_vars[i]
    if assign[variable - 1] == -1 {
      return variable
    }
    i -= 1
  }
  0
}

///|
/// 矩阵是否把 `variable` 作为主元变量（搜索期跳过其决策）。
fn GaussMatrix::has_pivot(self : GaussMatrix, variable : Int32) -> Bool {
  if variable < 1 || variable > self.max_var {
    return false
  }
  self.pivot[variable - 1]
}

///|
/// 把变量重新加入存在表（用于插入新行）。
fn GaussMatrix::presence_add(self : GaussMatrix, row_index : Int32) -> Unit {
  let active = self.row_active[row_index]
  let mut wi = 0
  while wi < self.words {
    let mut word = active[wi]
    while word != 0UL {
      let variable = wi * 64 + gauss_trailing_zeros(word) + 1
      let slot = self.presence_index[variable]
      let row_slot = row_index / 64
      self.presence[slot][row_slot] = self.presence[slot][row_slot] |
        (1UL << (row_index % 64).to_int())
      word = word & (word - 1UL)
    }
    wi += 1
  }
}

///|
/// 用当前赋值重建既约阶梯形：已赋值变量从 `row_active` 中消去并吸收进右值，
/// 再对未赋值列做一次确定性 Gauss-Jordan 消元。结果写入 `row_*`，并刷新
/// `pivot/free_vars` 供决策使用；首个矛盾行下标写入 `conflict_row`。
fn GaussMatrix::rebuild(self : GaussMatrix, assign : Array[Int32]) -> Unit {
  let mut out_count = 0
  self.conflict_row = -1
  // 重置重建期索引。
  for variable in self.tracked {
    self.pivot_row[variable] = -1
    let slot = self.presence_index[variable]
    let words = self.presence[slot]
    let mut wi = 0
    while wi < self.row_words {
      words[wi] = 0UL
      wi += 1
    }
  }
  let mut equation = 0
  while equation < self.eq_full.length() && self.conflict_row < 0 {
    let slot = out_count
    let full = self.row_full[slot]
    let active = self.row_active[slot]
    gauss_mask_copy(full, self.eq_full[equation])
    gauss_mask_copy(active, self.eq_full[equation])
    let mut rhs = self.eq_rhs[equation]
    // 代入当前赋值：从活跃位集消去并吸收右值。
    let mut wi = 0
    while wi < self.words {
      let mut word = full[wi]
      while word != 0UL {
        let variable = wi * 64 + gauss_trailing_zeros(word) + 1
        let value = assign[variable - 1]
        if value != -1 {
          gauss_mask_clear(active, variable)
          rhs = rhs ^ value
        }
        word = word & (word - 1UL)
      }
      wi += 1
    }
    // 对已有主元消元：只按当前行中出现的位查主元索引。
    let mut reducing = true
    while reducing {
      reducing = false
      wi = 0
      while wi < self.words {
        let mut word = active[wi]
        while word != 0UL {
          let variable = wi * 64 + gauss_trailing_zeros(word) + 1
          let pivot_row = self.pivot_row[variable]
          if pivot_row >= 0 {
            gauss_mask_xor(active, self.row_active[pivot_row])
            gauss_mask_xor(full, self.row_full[pivot_row])
            rhs = rhs ^ self.row_rhs[pivot_row]
            reducing = true
            break
          }
          word = word & (word - 1UL)
        }
        if reducing {
          break
        }
        wi += 1
      }
    }
    if gauss_mask_empty(active) {
      if rhs != 0 {
        self.conflict_row = slot
      }
      equation += 1
      continue
    }
    let pivot_variable = gauss_highest_variable(active)
    // 把新主元从旧行消去，保持既约阶梯形；用存在表只访问含该变量的行。
    let pivot_slot = self.presence_index[pivot_variable]
    let pivot_rows = self.presence[pivot_slot]
    let mut rw = 0
    while rw < self.row_words {
      let mut bits = pivot_rows[rw]
      while bits != 0UL {
        // presence 的第 k 位对应行 k（0-based，由 presence_add 置位），这里必须
        // 用同一编号，否则反向消去会错行并跳过第 0 行，既约阶梯形不成立。
        let row_index = rw * 64 + gauss_trailing_zeros(bits)
        if row_index < out_count {
          let target_active = self.row_active[row_index]
          let target_full = self.row_full[row_index]
          let mut wj = 0
          while wj < self.words {
            let old = target_active[wj]
            let next = old ^ active[wj]
            target_active[wj] = next
            let mut changed = old ^ next
            while changed != 0UL {
              let variable = wj * 64 + gauss_trailing_zeros(changed) + 1
              let slot_index = self.presence_index[variable]
              let target_rows = self.presence[slot_index]
              target_rows[row_index / 64] = target_rows[row_index / 64] ^
                (1UL << (row_index % 64).to_int())
              changed = changed & (changed - 1UL)
            }
            target_full[wj] = target_full[wj] ^ full[wj]
            wj += 1
          }
          self.row_rhs[row_index] = self.row_rhs[row_index] ^ rhs
        }
        bits = bits & (bits - 1UL)
      }
      rw += 1
    }
    self.row_pivot[slot] = pivot_variable
    self.row_rhs[slot] = rhs
    self.pivot_row[pivot_variable] = slot
    self.presence_add(slot)
    out_count += 1
    equation += 1
  }
  self.row_count = out_count
  // 刷新主元标记与自由变量表。
  for variable in self.tracked {
    self.pivot[variable - 1] = false
  }
  let mut ri = 0
  while ri < out_count {
    self.pivot[self.row_pivot[ri] - 1] = true
    ri += 1
  }
  let mut free_count = 0
  for variable in self.tracked {
    if !self.pivot[variable - 1] {
      self.free_vars[free_count] = variable
      free_count += 1
    }
  }
  self.free_count = free_count
}

///|
/// 构造解释子句：目标文字在前（若 `target != 0`），随后按变量升序取该行
/// 完整支撑内重建快照时已赋值变量相反的文字。当前赋值下除目标文字外全部为假。
fn GaussMatrix::explanation(
  self : GaussMatrix,
  row_index : Int32,
  target : Int32,
  target_value : Int32,
  assign : Array[Int32],
) -> Array[Literal] {
  let literals : Array[Literal] = []
  if target != 0 {
    literals.push(literal(target, negated=target_value == 0))
  }
  let row = self.row_full[row_index]
  let active = self.row_active[row_index]
  let mut words_index = 0
  while words_index < self.words {
    let mut word = row[words_index]
    while word != 0UL {
      let bit = gauss_trailing_zeros(word)
      let variable = words_index * 64 + bit + 1
      // 只取重建快照时已赋值的变量：full 中不在 active 内的位。同一批推导
      // 期间新增的赋值不参与该行的右值，若写入子句会得到过强（不合法）子句。
      if variable != target && !gauss_mask_has(active, variable) {
        let value = assign[variable - 1]
        // 防御：快照内已赋值的变量在解释构造时仍必须赋值。回溯会先触发
        // 矩阵重建（trail 变短），因此该不变量在正常流程下始终成立。
        debug_assert(fn() { value != -1 })
        literals.push(literal(variable, negated=value == 1))
      }
      word = word & (word - 1UL)
    }
    words_index += 1
  }
  literals
}

///|
/// N18：解释子句去重键，按 (pivot, target, 解释文字) 构造。
/// 文字顺序固定为解释子句的排列顺序（目标在前、其余按变量升序），
/// 因此同一条解释总是得到同一个键。
fn gauss_explanation_key(
  pivot : Int32,
  target : Int32,
  literals : Array[Literal],
) -> String {
  let buf = StringBuilder()
  buf.write_string("\{pivot}:\{target}:")
  for lit in literals {
    buf.write_string(lit_code(lit).to_string())
    buf.write_char(',')
  }
  buf.to_string()
}

///|
/// N18：校验子句库中 `index` 位置的文字与 `literals` 完全一致。学习库精简
/// 会移动子句下标，命中缓存后必须逐字比对，避免把去重键错误地映射到别的子句。
fn gauss_clause_matches(
  clauses : ClauseStore,
  index : Int32,
  literals : Array[Literal],
) -> Bool {
  if index < 0 || index >= clauses.count {
    return false
  }
  let base = clauses.offsets[index]
  let length = clauses.lengths[index]
  if length != literals.length() {
    return false
  }
  let mut i = 0
  while i < length {
    if clauses.literals[base + i] != lit_code(literals[i]) {
      return false
    }
    i += 1
  }
  true
}
