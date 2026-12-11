///|
/// 顺序 watched-literal CDCL 内核。watch 表以“已为 true 的 trail code”为键，
/// 表项是被监视文字取反后会触发处理的子句下标。
fn negate_lit(lit : Literal) -> Literal {
  { variable: lit.variable, negated: !lit.negated, }
}

///|
fn lit_code(lit : Literal) -> Int32 {
  lit.variable * 2 + lit.negated.to_int()
}

///|
fn literal_from_code(code : Int32) -> Literal {
  { variable: code / 2, negated: code % 2 == 1, }
}

///|
/// 以 `lit_code` 编码求值；与 `lit_value` 逐分支等价，但只做整数下标访问。
fn lit_value_code(assign : Array[Int32], code : Int32) -> Int32 {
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
/// 打包子句存储：全部文字以 `lit_code` 连续存放在 `literals` 中，按子句
/// 下标用 `offsets`/`lengths` 定位；`learnt` 与求解器中的 `lbds` 平行。
///
/// 子句顺序、子句内文字顺序与外层 `Array[Clause]` 完全一致；原句区与学习区
/// 的边界仍由调用方的 `first_learnt` 维护。watch 与原因链只保存子句下标。
priv struct ClauseStore {
  mut count : Int32
  mut literals : Array[Int32]
  mut offsets : Array[Int32]
  mut lengths : Array[Int32]
  mut learnt : Array[Bool]
}

///|
fn ClauseStore::new() -> ClauseStore {
  { count: 0, literals: [], offsets: [], lengths: [], learnt: [], }
}

///|
fn ClauseStore::from_clauses(clauses : Array[Clause]) -> ClauseStore {
  let store = ClauseStore::new()
  for clause in clauses {
    store.push_literals(clause.literals, clause.learnt)
  }
  store
}

///|
/// 追加一条子句（文字由 `Literal` 数组编码）。只读取输入数组，不持有引用。
fn ClauseStore::push_literals(
  self : ClauseStore,
  literals : Array[Literal],
  learnt : Bool,
) -> Unit {
  self.offsets.push(self.literals.length())
  self.lengths.push(literals.length())
  self.learnt.push(learnt)
  for lit in literals {
    self.literals.push(lit_code(lit))
  }
  self.count += 1
}

///|
/// 把一条子句写到预留的空槽位；文字追加到 `literals` 末尾。
fn ClauseStore::set_clause(
  self : ClauseStore,
  index : Int32,
  clause : Clause,
) -> Unit {
  self.offsets[index] = self.literals.length()
  self.lengths[index] = clause.literals.length()
  self.learnt[index] = clause.learnt
  for lit in clause.literals {
    self.literals.push(lit_code(lit))
  }
}

///|
/// 覆盖一条子句的文字（仅用于去重收缩），长度同步更新。
fn ClauseStore::set_codes(
  self : ClauseStore,
  index : Int32,
  codes : Array[Int32],
) -> Unit {
  let offset = self.offsets[index]
  let length = codes.length()
  let mut k = 0
  while k < length {
    self.literals[offset + k] = codes[k]
    k += 1
  }
  self.lengths[index] = length
}

///|
fn ClauseStore::to_literals(
  self : ClauseStore,
  index : Int32,
) -> Array[Literal] {
  let output : Array[Literal] = []
  let offset = self.offsets[index]
  let length = self.lengths[index]
  let mut k = 0
  while k < length {
    output.push(literal_from_code(self.literals[offset + k]))
    k += 1
  }
  output
}

///|
fn ClauseStore::to_clause(self : ClauseStore, index : Int32) -> Clause {
  { literals: self.to_literals(index), learnt: self.learnt[index], }
}

///|
/// 在 `start` 处插入 `count` 个空槽位（供增量追加原句），已有子句的相对
/// 顺序不变；文字数组不动，已有子句的 offsets 保持有效。
fn ClauseStore::insert_gap(
  self : ClauseStore,
  start : Int32,
  count : Int32,
) -> Unit {
  let old_count = self.count
  let new_count = old_count + count
  let offsets : Array[Int32] = Array::make(new_count, 0)
  let lengths : Array[Int32] = Array::make(new_count, 0)
  let learnt : Array[Bool] = Array::make(new_count, false)
  let mut i = 0
  while i < start {
    offsets[i] = self.offsets[i]
    lengths[i] = self.lengths[i]
    learnt[i] = self.learnt[i]
    i += 1
  }
  while i < old_count {
    offsets[i + count] = self.offsets[i]
    lengths[i + count] = self.lengths[i]
    learnt[i + count] = self.learnt[i]
    i += 1
  }
  self.count = new_count
  self.offsets = offsets
  self.lengths = lengths
  self.learnt = learnt
}

///|
/// 按保留顺序压缩学习区，`deleted` 以 `first_learnt` 为零点。
/// 原句区始终保留；返回压缩后的子句总数。
fn ClauseStore::compact(
  self : ClauseStore,
  first_learnt : Int32,
  deleted : Array[Bool],
) -> Int32 {
  let old_count = self.count
  let literals : Array[Int32] = []
  let offsets : Array[Int32] = []
  let lengths : Array[Int32] = []
  let learnt : Array[Bool] = []
  let mut ci = 0
  while ci < old_count {
    let keep = ci < first_learnt || !deleted[ci - first_learnt]
    if keep {
      let offset = self.offsets[ci]
      let length = self.lengths[ci]
      offsets.push(literals.length())
      lengths.push(length)
      learnt.push(self.learnt[ci])
      let mut k = 0
      while k < length {
        literals.push(self.literals[offset + k])
        k += 1
      }
    }
    ci += 1
  }
  let kept = offsets.length()
  self.count = kept
  self.literals = literals
  self.offsets = offsets
  self.lengths = lengths
  self.learnt = learnt
  kept
}

///|
fn normalize_clauses(input : Array[Clause]) -> (Array[Clause], Int32) raise {
  let mut max_var = 0
  let output : Array[Clause] = []
  for raw in input {
    if raw.learnt {
      raise ParseError("solve 只接受原始子句；learnt 必须为 false")
    }
    let seen : @hashmap.HashMap[Int32, Bool] = @hashmap.HashMap([])
    let literals : Array[Literal] = []
    let mut tautology = false
    for lit in raw.literals {
      if lit.variable <= 0 {
        raise ParseError("变量编号必须为正整数：\{lit.variable}")
      }
      if lit.variable > max_var {
        max_var = lit.variable
      }
      let key = lit_code(lit)
      if seen.contains(lit_code(negate_lit(lit))) {
        tautology = true
      } else if !seen.contains(key) {
        seen.set(key, true)
        literals.push(lit)
      }
    }
    if !tautology {
      output.push({ literals, learnt: false, })
    }
  }
  (output, max_var)
}

///|
/// 以文字 code（`variable * 2 + negated`）直接索引的 watch 表。
///
/// 槽位 `code` 保存“把该文字置真会触发处理”的子句列表，每项为
/// `[子句下标, blocker_code]` 二元组；blocker 是子句内另一个被监视文字的
/// code，用于在真值时跳过子句读取。空槽为 `None`，避免为未使用的文字分配
/// 列表。每个列表内部的插入顺序保持不变，跨槽位的遍历顺序不影响任何判定。
priv struct WatchTable {
  mut items : Array[Array[Int32]?]
}

///|
fn WatchTable::new(max_var : Int32) -> WatchTable {
  let items : Array[Array[Int32]?] = Array::make(2 * max_var + 2, None)
  { items, }
}

///|
/// 扩容到至少容纳 `max_var` 对应的最大 code（`2 * max_var + 1`），
/// 已存在的列表原样保留。
fn WatchTable::grow(self : WatchTable, max_var : Int32) -> Unit {
  let needed = 2 * max_var + 2
  if needed > self.items.length() {
    let old = self.items
    let next : Array[Array[Int32]?] = Array::make(needed, None)
    let mut i = 0
    while i < old.length() {
      next[i] = old[i]
      i += 1
    }
    self.items = next
  }
}

///|
/// 按文字 code 直接取列表；越界或空槽返回 `None`。
fn WatchTable::get(self : WatchTable, code : Int32) -> Array[Int32]? {
  if code >= 0 && code < self.items.length() {
    self.items[code]
  } else {
    None
  }
}

///|
/// 把一条 watch 追加到该文字 code 的列表。列表按条目存成
/// `[clause_index, blocker_code, ...]` 两元组：`blocker_code` 是子句内另一个
/// 被监视文字的 code，blocker 为真时 propagate 无需读取子句即可跳过。
/// 它不改变单步传播结果，但会改变 watch 迁移时机，从而改变搜索轨迹。
fn WatchTable::push_code(
  self : WatchTable,
  code : Int32,
  clause_index : Int32,
  blocker : Int32,
) -> Unit {
  if code >= self.items.length() {
    self.grow(code / 2)
  }
  match self.items[code] {
    Some(list) => {
      list.push(clause_index)
      list.push(blocker)
    }
    None => {
      let list : Array[Int32] = [clause_index, blocker]
      self.items[code] = Some(list)
    }
  }
}

///|
/// 把子句下标追加到该文字的 watch 列表；列表按需创建。
fn WatchTable::add(
  self : WatchTable,
  lit : Literal,
  other : Literal,
  clause_index : Int32,
) -> Unit {
  self.push_code(lit_code(lit), clause_index, lit_code(other))
}

///|
/// 遍历全部非空 watch 列表；跳过空槽，列表内部顺序不变。
fn WatchTable::for_each(self : WatchTable, f : (Array[Int32]) -> Unit) -> Unit {
  let mut i = 0
  while i < self.items.length() {
    match self.items[i] {
      Some(list) => f(list)
      None => ()
    }
    i += 1
  }
}

///|
/// 内核函数对 watch 容器的最小抽象。
///
/// 默认求解路径只实例化为按 code 直接索引的 `WatchTable`；白盒测试仍可传入
/// 原先的 `HashMap` 版本，两种实现语义一致，泛型实例化后热路径不经过哈希。
priv trait WatchStore {
  fn watch_add(
    self : Self,
    lit : Literal,
    other : Literal,
    clause_index : Int32,
  ) -> Unit
  fn watch_add_code(
    self : Self,
    code : Int32,
    blocker : Int32,
    clause_index : Int32,
  ) -> Unit
  fn watch_get(self : Self, code : Int32) -> Array[Int32]?
  fn watch_for_each(self : Self, f : (Array[Int32]) -> Unit) -> Unit
}

///|
impl WatchStore for WatchTable with fn watch_add(self, lit, other, clause_index) {
  self.add(lit, other, clause_index)
}

///|
impl WatchStore for WatchTable with fn watch_add_code(
  self,
  code,
  blocker,
  clause_index,
) {
  self.push_code(code, clause_index, blocker)
}

///|
impl WatchStore for WatchTable with fn watch_get(self, code) {
  self.get(code)
}

///|
impl WatchStore for WatchTable with fn watch_for_each(self, f) {
  self.for_each(f)
}

///|
#warnings("-unused_value")
impl WatchStore for @hashmap.HashMap[Int32, Array[Int32]] with fn watch_add(
  self,
  lit,
  other,
  clause_index,
) {
  let list = self.get_or_init(lit_code(lit), fn() { [] })
  list.push(clause_index)
  list.push(lit_code(other))
}

///|
#warnings("-unused_value")
impl WatchStore for @hashmap.HashMap[Int32, Array[Int32]] with fn watch_add_code(
  self,
  code,
  blocker,
  clause_index,
) {
  let list = self.get_or_init(code, fn() { [] })
  list.push(clause_index)
  list.push(blocker)
}

///|
#warnings("-unused_value")
impl WatchStore for @hashmap.HashMap[Int32, Array[Int32]] with fn watch_get(
  self,
  code,
) {
  self.get(code)
}

///|
#warnings("-unused_value")
impl WatchStore for @hashmap.HashMap[Int32, Array[Int32]] with fn watch_for_each(
  self,
  f,
) {
  for list in self.values() {
    f(list)
  }
}

///|
/// key 是使被监视文字变 false 的 true code，即被监视文字取反后的 code。
fn[T : WatchStore] add_watch(
  watches : T,
  lit : Literal,
  other : Literal,
  clause_index : Int32,
) -> Unit {
  watches.watch_add(lit, other, clause_index)
}

///|
fn[T : WatchStore] propagate(
  watches : T,
  clauses : ClauseStore,
  assign : Array[Int32],
  levels : Array[Int32],
  reasons : Array[Int32],
  trail : Array[Int32],
  qhead : @ref.Ref[Int32],
  level : Int32,
  use_blockers : Bool,
) -> Int32? {
  // 打包存储的数组直接取出：热循环只做整数下标访问，不构造 `Clause`。
  let literals = clauses.literals
  let offsets = clauses.offsets
  let lengths = clauses.lengths
  while qhead.val < trail.length() {
    let code = trail[qhead.val]
    qhead.val += 1
    guard watches.watch_get(code) is Some(list) else { continue }
    let mut read = 0
    let mut write = 0
    while read < list.length() {
      let ci = list[read]
      let blocker = list[read + 1]
      read += 2
      // blocker 快速路径：blocker 为真即子句已满足，保留 watch 并跳过子句读取。
      // blocker 始终是子句内文字，因此该判断与“另一个 watch 为真”同真。
      // 它不改变单步传播结果，但会改变 watch 迁移时机，从而改变后续搜索轨迹；
      // CDCL 正确性、冲突检测与模型校验不受影响。
      let blocker_value = assign[blocker / 2 - 1]
      if use_blockers &&
        (if blocker % 2 == 1 { blocker_value == 0 } else { blocker_value == 1 }) {
        list[write] = ci
        list[write + 1] = blocker
        write += 2
        continue
      }
      let base = offsets[ci]
      let length = lengths[ci]
      if length < 2 {
        continue
      }
      let l0 = literals[base]
      let l1 = literals[base + 1]
      let l0_false = (l0 ^ 1) == code
      let l1_false = (l1 ^ 1) == code
      if l0_false == l1_false {
        continue
      }
      let false_side = if l0_false { 0 } else { 1 }
      let other = if l0_false { l1 } else { l0 }
      let other_value = lit_value_code(assign, other)
      if other_value == 1 {
        list[write] = ci
        list[write + 1] = other
        write += 2
        continue
      }

      let mut replacement = -1
      let mut k = 2
      while k < length {
        // 标准两 watch 不变量：false 不迁移，true 和 undefined 可迁移。
        if lit_value_code(assign, literals[base + k]) != -1 {
          replacement = k
          break
        }
        k += 1
      }
      if replacement >= 0 {
        let new_lit = literals[base + replacement]
        literals[base + false_side] = new_lit
        literals[base + replacement] = if false_side == 0 { l0 } else { l1 }
        watches.watch_add_code(
          new_lit ^ 1,
          if use_blockers {
            other
          } else {
            new_lit
          },
          ci,
        )
      } else {
        list[write] = ci
        list[write + 1] = other
        write += 2
        if other_value == -1 {
          while read < list.length() {
            list[write] = list[read]
            list[write + 1] = list[read + 1]
            read += 2
            write += 2
          }
          while list.length() > write {
            ignore(list.pop())
          }
          return Some(ci)
        }
        if other_value == 0 {
          let v = other / 2 - 1
          assign[v] = if other % 2 == 1 { 0 } else { 1 }
          levels[v] = level
          reasons[v] = ci
          trail.push(other)
        }
      }
    }
    while list.length() > write {
      ignore(list.pop())
    }
  }
  None
}

///|
/// VSIDS 变量选择用的二叉最大堆。排序规则与线性扫描完全一致：
/// 活动度高者优先；活动度相等时变量编号小者优先。
/// 堆中保存全部尚未被弹出的变量，已赋值变量可能短暂残留，取出时跳过。
priv struct VarHeap {
  heap : Array[Int32]
  position : Array[Int32]
  present : Array[Bool]
}

///|
fn var_heap_new(size : Int32) -> VarHeap {
  {
    heap: [],
    position: Array::makei(size, fn(_) { -1 }),
    present: Array::make(size, false),
  }
}

///|
/// a 是否严格优于 b。活动度相同时编号小者优先，与历史线性扫描的 tie-break 一致。
fn var_heap_better(activity : Array[Double], a : Int32, b : Int32) -> Bool {
  let left = activity[a - 1]
  let right = activity[b - 1]
  if left != right {
    left > right
  } else {
    a < b
  }
}

///|
fn var_heap_swap(heap : VarHeap, i : Int32, j : Int32) -> Unit {
  let a = heap.heap[i]
  let b = heap.heap[j]
  heap.heap[i] = b
  heap.heap[j] = a
  heap.position[a - 1] = j
  heap.position[b - 1] = i
}

///|
fn var_heap_sift_up(
  activity : Array[Double],
  self : VarHeap,
  index : Int32,
) -> Unit {
  let mut i = index
  while i > 0 {
    let parent = (i - 1) / 2
    if var_heap_better(activity, self.heap[i], self.heap[parent]) {
      var_heap_swap(self, i, parent)
      i = parent
    } else {
      break
    }
  }
}

///|
fn var_heap_sift_down(
  activity : Array[Double],
  self : VarHeap,
  index : Int32,
) -> Unit {
  let n = self.heap.length()
  let mut i = index
  let running = true
  while running {
    let left = i * 2 + 1
    if left >= n {
      break
    }
    let right = left + 1
    let mut best = left
    if right < n && var_heap_better(activity, self.heap[right], self.heap[left]) {
      best = right
    }
    if var_heap_better(activity, self.heap[best], self.heap[i]) {
      var_heap_swap(self, i, best)
      i = best
    } else {
      break
    }
  }
}

///|
fn var_heap_insert(
  activity : Array[Double],
  self : VarHeap,
  variable : Int32,
) -> Unit {
  if self.present[variable - 1] {
    return
  }
  self.present[variable - 1] = true
  let index = self.heap.length()
  self.position[variable - 1] = index
  self.heap.push(variable)
  var_heap_sift_up(activity, self, index)
}

///|
fn var_heap_pop(activity : Array[Double], self : VarHeap) -> Int32? {
  let n = self.heap.length()
  if n == 0 {
    return None
  }
  let top = self.heap[0]
  self.present[top - 1] = false
  self.position[top - 1] = -1
  let last = self.heap.pop().unwrap()
  if n > 1 {
    self.heap[0] = last
    self.position[last - 1] = 0
    var_heap_sift_down(activity, self, 0)
  }
  Some(top)
}

///|
/// 活动度 bump 后若变量仍在堆中，立即上浮恢复堆序。
fn var_heap_bump(
  activity : Array[Double],
  self : VarHeap,
  variable : Int32,
  increment : Double,
) -> Unit {
  let v = variable - 1
  activity[v] += increment
  if self.present[v] {
    var_heap_sift_up(activity, self, self.position[v])
  }
}

///|
/// 确定性 EMA 活动度 bump：每次冲突中变量被登记一次，活动度按
/// `activity = (1 - alpha) * activity + alpha` 更新，目标值为 1。只使用冲突
/// 分析顺序与固定浮点运算，不读取墙钟、随机源或哈希迭代顺序。活动度恒在
/// `[0, 1]`，无需 VSIDS 的增量缩放。
fn var_heap_bump_ema(
  activity : Array[Double],
  self : VarHeap,
  variable : Int32,
  alpha : Double,
) -> Unit {
  let v = variable - 1
  activity[v] = (1.0 - alpha) * activity[v] + alpha
  if self.present[v] {
    var_heap_sift_up(activity, self, self.position[v])
  }
}

///|
/// 第一 UIP 分析。所有登记的 seen 变量，包括异常路径，均在返回前清 false。
fn analyze(
  conflict : Int32,
  clauses : ClauseStore,
  levels : Array[Int32],
  reasons : Array[Int32],
  trail : Array[Int32],
  seen : Array[Bool],
  activity : Array[Double],
  order : VarHeap,
  increment : Double,
  ema_alpha : Double,
  level : Int32,
) -> (Array[Literal], Int32) raise {
  let learnt : Array[Literal] = [{ variable: 0, negated: false, }]
  let to_clear : Array[Int32] = []
  let mut path_count = 0
  let mut p_code = 0
  let mut index = trail.length() - 1
  let mut ci = conflict
  let mut first = true
  while first || path_count > 0 {
    first = false
    let base = clauses.offsets[ci]
    let length = clauses.lengths[ci]
    let mut k = 0
    while k < length {
      let q_code = clauses.literals[base + k]
      k += 1
      if q_code == p_code {
        continue
      }
      let q_variable = q_code / 2
      let v = q_variable - 1
      if seen[v] || levels[v] == 0 {
        continue
      }
      seen[v] = true
      to_clear.push(v)
      if ema_alpha == 0.0 {
        var_heap_bump(activity, order, q_variable, increment)
      } else {
        var_heap_bump_ema(activity, order, q_variable, ema_alpha)
      }
      if levels[v] == level {
        path_count += 1
      } else {
        learnt.push(literal_from_code(q_code))
      }
    }
    let mut found = false
    while index >= 0 {
      let code = trail[index]
      let v = code / 2 - 1
      if seen[v] {
        p_code = code
        seen[v] = false
        index -= 1
        found = true
        break
      }
      index -= 1
    }
    if !found {
      for v in to_clear {
        seen[v] = false
      }
      raise ParseError("内部冲突分析失败：未找到决策变量")
    }
    path_count -= 1
    if path_count > 0 {
      ci = reasons[p_code / 2 - 1]
      if ci < 0 {
        for v in to_clear {
          seen[v] = false
        }
        raise ParseError("内部冲突分析失败：缺少蕴含原因")
      }
    }
  }
  learnt[0] = negate_lit(literal_from_code(p_code))
  // ccmin_mode=2：此时 seen 仍标记着学习子句中的低层文字，先做递归最小化，
  // 再统一清理 seen；最小化后重新计算回溯层。
  minimize_learnt(learnt, clauses, levels, reasons, seen)
  for v in to_clear {
    seen[v] = false
  }

  let mut backtrack_level = 0
  if learnt.length() > 1 {
    let mut max_index = 1
    let mut i = 2
    while i < learnt.length() {
      if levels[learnt[i].variable - 1] > levels[learnt[max_index].variable - 1] {
        max_index = i
      }
      i += 1
    }
    let tmp = learnt[1]
    learnt[1] = learnt[max_index]
    learnt[max_index] = tmp
    backtrack_level = levels[learnt[1].variable - 1]
  }
  (learnt, backtrack_level)
}

///|
fn enqueue_learnt(
  learnt : Array[Literal],
  assign : Array[Int32],
  levels : Array[Int32],
  reasons : Array[Int32],
  trail : Array[Int32],
  level : Int32,
  clause_index : Int32,
) -> Unit raise {
  let lit = learnt[0]
  let v = lit.variable - 1
  if assign[v] != -1 {
    raise ParseError(
      "内部错误：断言文字已赋值 var=\{lit.variable} value=\{assign[v]} level=\{level}",
    )
  }
  assign[v] = if lit.negated { 0 } else { 1 }
  levels[v] = level
  reasons[v] = clause_index
  trail.push(lit_code(lit))
}

///|
/// 按文字 code 入队；与 `enqueue_learnt` 的赋值、层、原因与 trail 写入等价。
fn enqueue_code(
  code : Int32,
  assign : Array[Int32],
  levels : Array[Int32],
  reasons : Array[Int32],
  trail : Array[Int32],
  level : Int32,
  clause_index : Int32,
) -> Unit raise {
  let v = code / 2 - 1
  if assign[v] != -1 {
    raise ParseError(
      "内部错误：断言文字已赋值 var=\{code / 2} value=\{assign[v]} level=\{level}",
    )
  }
  assign[v] = if code % 2 == 1 { 0 } else { 1 }
  levels[v] = level
  reasons[v] = clause_index
  trail.push(code)
}

///|
fn cancel_until(
  target : Int32,
  trail : Array[Int32],
  levels : Array[Int32],
  reasons : Array[Int32],
  assign : Array[Int32],
  saved : Array[Bool],
  qhead : @ref.Ref[Int32],
  activity : Array[Double],
  order : VarHeap,
) -> Unit {
  while trail.length() > target {
    let code = trail.pop().unwrap()
    let v = code / 2 - 1
    saved[v] = assign[v] == 0
    assign[v] = -1
    reasons[v] = -1
    levels[v] = 0
    // 重新进入未赋值状态，放回 VSIDS 堆；堆序按当前活动度恢复。
    var_heap_insert(activity, order, v + 1)
  }
  if qhead.val > trail.length() {
    qhead.val = trail.length()
  }
}

///|
fn validate_model(input : Array[Clause], model : Array[Literal]) -> Unit raise {
  for clause in input {
    for lit in clause.literals {
      if lit.variable < 1 || lit.variable > model.length() {
        raise ParseError("MODEL_MISSING")
      }
    }
    let mut satisfied = false
    for lit in clause.literals {
      let value = model[lit.variable - 1]
      if value.variable == lit.variable && value.negated == lit.negated {
        satisfied = true
        break
      }
    }
    if !satisfied {
      raise ParseError("MODEL_UNSAT")
    }
  }
}

///|
/// 与 `validate_model` 等价的打包存储版本：按子句顺序检查文字范围与满足性。
fn validate_model_packed(
  clauses : ClauseStore,
  model : Array[Literal],
) -> Unit raise {
  let mut ci = 0
  while ci < clauses.count {
    let base = clauses.offsets[ci]
    let length = clauses.lengths[ci]
    let mut k = 0
    while k < length {
      let v = clauses.literals[base + k] / 2
      if v < 1 || v > model.length() {
        raise ParseError("MODEL_MISSING")
      }
      k += 1
    }
    let mut satisfied = false
    k = 0
    while k < length {
      let code = clauses.literals[base + k]
      let v = code / 2
      let value = model[v - 1]
      if value.variable == v && value.negated == (code % 2 == 1) {
        satisfied = true
        break
      }
      k += 1
    }
    if !satisfied {
      raise ParseError("MODEL_UNSAT")
    }
    ci += 1
  }
}

///|
/// `SearchState::search` 的模型校验输入：一次性路径使用公开的原始子句数组，
/// 增量路径直接校验打包存储，避免每次求解重建 `Array[Clause]`。
priv enum ModelInput {
  RawClauses(Array[Clause])
  PackedClauses(ClauseStore)
}

///|
fn luby(base : Int32, index : Int32) -> Int32 {
  let mut size : Int32 = 1
  let mut seq : Int32 = 0
  while size < index + 1 {
    size = 2 * size + 1
    seq += 1
  }
  let mut n = index + 1
  while size - 1 != n {
    size = (size - 1) / 2
    seq -= 1
    n %= size
  }
  let mut result : Int32 = 1
  let mut i : Int32 = 0
  while i < seq {
    result *= base
    i += 1
  }
  result
}

///|
/// LBD（decision level distance）：子句中出现的不同决策层数量。
/// `mark` 以 `stamp` 作为戳记，避免每次重新分配或清空数组。
fn clause_lbd(
  literals : Array[Literal],
  levels : Array[Int32],
  mark : Array[Int32],
  stamp : Int32,
) -> Int32 {
  let mut lbd = 0
  for lit in literals {
    let level = levels[lit.variable - 1]
    if mark[level] != stamp {
      mark[level] = stamp
      lbd += 1
    }
  }
  lbd
}

///|
/// MiniSat `litRedundant`：判断 `lit` 是否可由当前学习子句中其余已 seen 的
/// 文字通过蕴含图完全解释。成功返回 true；失败时回退本次新增的 seen 标记。
/// 使用显式栈而非递归，遍历顺序由原因子句的当前文字顺序决定，保持确定性。
fn lit_redundant(
  lit : Literal,
  clauses : ClauseStore,
  levels : Array[Int32],
  reasons : Array[Int32],
  seen : Array[Bool],
  abstract_levels : Int32,
  stack : Array[Literal],
  to_clear : Array[Int32],
) -> Bool {
  let top = to_clear.length()
  while stack.length() > 0 {
    ignore(stack.pop())
  }
  stack.push(lit)
  while stack.length() > 0 {
    let p = stack.pop().unwrap()
    let reason = reasons[p.variable - 1]
    if reason < 0 {
      // 决策文字无法被蕴含图解释。
      let mut j = top
      while j < to_clear.length() {
        seen[to_clear[j]] = false
        j += 1
      }
      to_clear.truncate(top)
      return false
    }
    let base = clauses.offsets[reason]
    let length = clauses.lengths[reason]
    let mut k = 0
    while k < length {
      let q_code = clauses.literals[base + k]
      k += 1
      // 原因子句中被传播文字的位置由 watch 顺序决定，按变量跳过而非按下标。
      let q_variable = q_code / 2
      if q_variable == p.variable {
        continue
      }
      let v = q_variable - 1
      if seen[v] || levels[v] == 0 {
        continue
      }
      let q_reason = reasons[v]
      if q_reason >= 0 && (abstract_levels & (1 << (levels[v] & 31))) != 0 {
        seen[v] = true
        stack.push(literal_from_code(q_code))
        to_clear.push(v)
      } else {
        let mut j = top
        while j < to_clear.length() {
          seen[to_clear[j]] = false
          j += 1
        }
        to_clear.truncate(top)
        return false
      }
    }
  }
  true
}

///|
/// 递归子句最小化（MiniSat ccmin_mode=2）：删除可被学习子句其余文字蕴含的
/// 文字。调用时 `seen` 必须仍标记着分析阶段收集的低层学习文字。
/// 只读取 levels/reasons/trail 派生的状态，不引入墙钟或随机性。
fn minimize_learnt(
  learnt : Array[Literal],
  clauses : ClauseStore,
  levels : Array[Int32],
  reasons : Array[Int32],
  seen : Array[Bool],
) -> Unit {
  let size = learnt.length()
  if size <= 1 {
    return
  }
  // 抽象层集合：原因链只可能落在学习文字已覆盖的决策层上。
  let mut abstract_levels : Int32 = 0
  let mut i = 1
  while i < size {
    abstract_levels = abstract_levels |
      (1 << (levels[learnt[i].variable - 1] & 31))
    i += 1
  }
  let stack : Array[Literal] = []
  let to_clear : Array[Int32] = []
  let mut write = 1
  i = 1
  while i < size {
    let lit = learnt[i]
    let reason = reasons[lit.variable - 1]
    let redundant = reason >= 0 &&
      lit_redundant(
        lit, clauses, levels, reasons, seen, abstract_levels, stack, to_clear,
      )
    if !redundant {
      learnt[write] = lit
      write += 1
    }
    i += 1
  }
  let mut j = 0
  while j < to_clear.length() {
    seen[to_clear[j]] = false
    j += 1
  }
  while learnt.length() > write {
    ignore(learnt.pop())
  }
}

///|
/// 在重启后的根层精简学习库，保留原顺序并重映射 watch 与赋值原因。
/// 若给定非负 `limit`，按 LBD 从高到低删除可删子句直到存活条数不超过上限；
/// 另按 `LBD > 4 且早于最新 20000 条` 删除旧长句。单元、二值、原始子句、
/// 仍被原因链引用的 locked 子句与 `protect` 指定的刚学到的子句始终保留。
fn[T : WatchStore] reduce_learnts(
  clauses : ClauseStore,
  lbds : Array[Int32],
  watches : T,
  reasons : Array[Int32],
  first_learnt : Int32,
  protect : Int32,
  proof : ProofOutput,
  limit~ : Int32 = -1,
  between_calls~ : Bool = false,
  aggressive~ : Bool = false,
  retain~ : Bool = true,
) -> Int32 raise {
  let old_count = clauses.count
  let remap = Array::make(old_count - first_learnt, -1)
  // 跨调用时根层赋值的原因仍指向学习子句，删除前必须保护并重映射。
  for reason in reasons {
    if reason >= first_learnt {
      remap[reason - first_learnt] = reason
    }
  }
  let deleted = Array::make(old_count - first_learnt, false)
  let candidates : Array[Int32] = []
  let mut live = 0
  for ci in first_learnt..<old_count {
    if !clauses.learnt[ci] {
      continue
    }
    live += 1
    if ci != protect &&
      clauses.lengths[ci] > 2 &&
      remap[ci - first_learnt] == -1 {
      if (!between_calls && lbds[ci] > 4 && (!retain || ci < old_count - 20000)) ||
        (aggressive && lbds[ci] > 4) {
        deleted[ci - first_learnt] = true
        live -= 1
      } else if limit >= 0 {
        candidates.push(ci)
      }
    }
  }
  if limit >= 0 && live > limit {
    // 优先删除高 LBD 子句，同分时删除较早加入的子句。存活数通常只略高于
    // 上限（每冲突 1 条），此时用线性选择取前 k 名，避免每次精简都对近
    // 2 万条候选排序；选出的集合与全排序前 k 名完全一致。
    let remove_count = (live - limit).min(candidates.length())
    if remove_count > 0 {
      if remove_count <= 64 {
        let mut picked = 0
        while picked < remove_count {
          let mut best = -1
          let mut i = 0
          while i < candidates.length() {
            let ci = candidates[i]
            if !deleted[ci - first_learnt] &&
              (
                best < 0 ||
                lbds[ci] > lbds[best] ||
                (lbds[ci] == lbds[best] && ci < best)
              ) {
              best = ci
            }
            i += 1
          }
          if best < 0 {
            break
          }
          deleted[best - first_learnt] = true
          picked += 1
        }
      } else {
        candidates.sort_by(fn(a, b) {
          if lbds[a] == lbds[b] {
            a.compare(b)
          } else {
            lbds[b].compare(lbds[a])
          }
        })
        for index in 0..<remove_count {
          deleted[candidates[index] - first_learnt] = true
        }
      }
    }
  }
  let mut kept = first_learnt
  for ci in first_learnt..<old_count {
    if deleted[ci - first_learnt] {
      proof.delete(clauses.to_literals(ci))
    } else {
      remap[ci - first_learnt] = kept
      if ci != kept {
        lbds[kept] = lbds[ci]
      }
      kept += 1
    }
  }
  if kept == old_count {
    return 0
  }
  watches.watch_for_each(fn(list) {
    let mut write = 0
    let mut i = 0
    while i < list.length() {
      let ci = list[i]
      let blocker = list[i + 1]
      let next = if ci < first_learnt { ci } else { remap[ci - first_learnt] }
      if next >= 0 {
        list[write] = next
        list[write + 1] = blocker
        write += 2
      }
      i += 2
    }
    let old_length = list.length()
    list.truncate(write)
    if write < old_length / 2 {
      list.shrink_to_fit()
    }
  })
  for i, reason in reasons {
    if reason >= first_learnt {
      reasons[i] = remap[reason - first_learnt]
    }
  }
  ignore(clauses.compact(first_learnt, deleted))
  lbds.truncate(kept)
  if kept - first_learnt < remap.length() / 2 {
    lbds.shrink_to_fit()
  }
  old_count - kept
}

///|
/// 搜索期 proof-safe 化简：只作用于学习子句区 `[first_learnt, end)`。
///
/// 允许且仅允许以下三类操作：
/// 1. 删除重言式学习子句；
/// 2. 删除被根层真值文字满足、且未被 `reasons` 引用（locked）的学习子句；
/// 3. 学习子句内重复文字按首次出现顺序去重（长度仍 >= 2 时重建 watch）。
///
/// 不新增或缩短非重言子句，不做 RAT/DRAT-UP，不修改原句区、赋值、层级或
/// 原因链语义。删除时按 `reduce_learnts` 的相同口径发出删除行（`NoProof` /
/// `Trace` 不产生行），并同步压缩 `clauses`/`lbds`、重映射 watch 与原因下标。
/// 返回删除的学习子句条数。
fn[T : WatchStore] inprocessing_learned(
  clauses : ClauseStore,
  lbds : Array[Int32],
  watches : T,
  assign : Array[Int32],
  levels : Array[Int32],
  reasons : Array[Int32],
  first_learnt : Int32,
  protect : Int32,
  proof : ProofOutput,
) -> Int32 raise {
  let old_count = clauses.count
  if first_learnt >= old_count {
    return 0
  }
  let span = old_count - first_learnt
  let locked = Array::make(span, false)
  for reason in reasons {
    if reason >= first_learnt && reason < old_count {
      locked[reason - first_learnt] = true
    }
  }
  let deleted = Array::make(span, false)
  let mut removed = 0
  for ci in first_learnt..<old_count {
    if ci == protect {
      continue
    }
    if !clauses.learnt[ci] {
      continue
    }
    let slot = ci - first_learnt
    // locked 子句仍被根层原因链引用，任何删除都会破坏原因链；保持原样。
    if locked[slot] {
      continue
    }
    let offset = clauses.offsets[ci]
    let length = clauses.lengths[ci]
    if ip_is_tautology_codes(clauses.literals, offset, length) ||
      ip_root_satisfied_codes(clauses.literals, offset, length, assign, levels) {
      proof.delete(clauses.to_literals(ci))
      deleted[slot] = true
      removed += 1
      continue
    }
    let deduped = ip_dedup_codes(clauses.literals, offset, length)
    // 去重保留首次出现，因此前两个文字通常不变；只有前两个文字本身重复时
    // deduped[1] 才会变化。那种情况下 watch 的第二个文字会失效，直接跳过，
    // 不重建 watch，避免在任意真值下把 watch 移到可能已为假的文字上。
    if deduped.length() != length &&
      deduped.length() >= 2 &&
      deduped[1] == clauses.literals[offset + 1] {
      clauses.set_codes(ci, deduped)
    }
  }
  if removed == 0 {
    return 0
  }
  let remap = Array::make(old_count, -1)
  for ci in 0..<first_learnt {
    remap[ci] = ci
  }
  let mut kept = first_learnt
  for ci in first_learnt..<old_count {
    if !deleted[ci - first_learnt] {
      remap[ci] = kept
      if ci != kept {
        lbds[kept] = lbds[ci]
      }
      kept += 1
    }
  }
  watches.watch_for_each(fn(list) {
    let mut write = 0
    let mut i = 0
    while i < list.length() {
      let index = list[i]
      let blocker = list[i + 1]
      let next = remap[index]
      if next >= 0 {
        list[write] = next
        list[write + 1] = blocker
        write += 2
      }
      i += 2
    }
    list.truncate(write)
  })
  for i, reason in reasons {
    if reason >= first_learnt && reason < old_count {
      let next = remap[reason]
      if next >= 0 {
        reasons[i] = next
      }
    }
  }
  ignore(clauses.compact(first_learnt, deleted))
  lbds.truncate(kept)
  old_count - kept
}

///|
/// 假设核心提取。`falsified` 是当前赋值下为假的假设，返回一组同样会导致
/// 冲突的假设子集（不一定最小）。从被证伪文字出发沿蕴含图反向遍历：
/// 遇到无原因的决策文字就把它加入核心，遇到有原因的文字就标记其原因子句
/// 中仍处于决策层的文字。只遍历根层以上的 trail。
fn analyze_final(
  falsified : Literal,
  clauses : ClauseStore,
  levels : Array[Int32],
  reasons : Array[Int32],
  trail : Array[Int32],
  seen : Array[Bool],
  root_boundary : Int32,
) -> Array[Literal] {
  let core : Array[Literal] = [falsified]
  let fv = falsified.variable - 1
  if trail.length() == root_boundary {
    return core
  }
  seen[fv] = true
  let mut index = trail.length() - 1
  while index >= root_boundary {
    let code = trail[index]
    let v = code / 2 - 1
    if seen[v] {
      let reason = reasons[v]
      if reason == -1 {
        // 决策文字。假设阶段产生的决策文字就是假设本身。
        core.push(literal_from_code(code))
      } else {
        let base = clauses.offsets[reason]
        let length = clauses.lengths[reason]
        let mut k = 0
        while k < length {
          let q_variable = clauses.literals[base + k] / 2
          k += 1
          if q_variable != v + 1 && levels[q_variable - 1] > 0 {
            seen[q_variable - 1] = true
          }
        }
      }
      seen[v] = false
    }
    index -= 1
  }
  seen[fv] = false
  core
}

///|
/// N16 局部 XOR 传播开关。N17 的 GF(2) 消元覆盖同样的传播并支持跨组推导，
/// 该局部路径保持关闭，仅保留供对照测试。
const XOR_PROPAGATION_ENABLED : Bool = false

///|
/// N17 XOR/Gauss 消元开关（仅非证明路径）。打开时对检测到的完整 XOR 组建立
/// GF(2) 矩阵并在 CDCL 内传播；没有 XOR 组时不建矩阵、不改变原有行为。
///
/// 按 N17 契约第 5 条默认关闭；N18 完成批量重建（每 256 冲突或回溯时重建）、
/// 解释子句去重与 Gauss 子句可删标记后，mdp-28-14-sat 仍在 budget=100000、
/// timeout=5000ms 下 UNKNOWN（见 `_build/graph-evidence/N18/no-change.txt`）。
/// 实测该实例的 Gauss 推导极少（5s 内 units=0、Gauss 冲突=0），瓶颈不是
/// 矩阵重建而是稀疏随机奇偶系统下跨组消元的边际收益；因此 N18 保持默认
/// 关闭。关闭后不执行 XOR 组检测、不分配矩阵，119 全量行为与基线一致。
const XOR_GAUSS_ENABLED : Bool = false

///|
/// 在 CNF 传播不动点后执行一轮有界 XOR 传播；冲突返回 reason 子句下标，
/// 单元蕴含用原句 reason 直接入 trail，保持 1UIP 分析链合法。
fn xor_propagate_batch(
  xor_groups : Array[XorGroup],
  clauses : ClauseStore,
  assign : Array[Int32],
  levels : Array[Int32],
  reasons : Array[Int32],
  trail : Array[Int32],
  decision_level : Int32,
) -> Int32? raise {
  if xor_groups.is_empty() {
    return None
  }
  let mut hits = 0
  while hits < XOR_PROPAGATION_BATCH {
    match xor_propagate(xor_groups, clauses, assign) {
      Some(action) => {
        if action.conflict {
          if action.reason >= 0 {
            return Some(action.reason)
          }
          return None
        }
        if assign[action.variable - 1] != -1 {
          return None
        }
        enqueue_code(
          if action.value == 1 {
            action.variable * 2
          } else {
            action.variable * 2 + 1
          },
          assign,
          levels,
          reasons,
          trail,
          decision_level,
          action.reason,
        )
        hits += 1
      }
      None => return None
    }
  }
  None
}

///|
/// N18：Gauss 批量重建间隔（冲突数）。矩阵不再是“每次赋值变化就重建”，
/// 而是每 `GAUSS_REBUILD_INTERVAL` 次冲突或 trail 变短（回溯/重启）时重建；
/// 其余传播不动点直接跳过矩阵，避免每轮 13×UInt64×row 的整表重建。
const GAUSS_REBUILD_INTERVAL : Int32 = 256

///|
/// N18：Gauss 解释子句去重。键由 (pivot, target, 解释文字) 组成；命中且
/// 子句库中该下标的文字完全一致时复用已有子句，不再追加，避免解释子句
/// 在反复重推中无限膨胀。返回（子句下标, 是否新增）。
fn SearchState::gauss_clause(
  self : SearchState,
  matrix : GaussMatrix,
  literals : Array[Literal],
  pivot : Int32,
  target : Int32,
  levels : Array[Int32],
  lbd_mark : Array[Int32],
  lbd_stamp : @ref.Ref[Int32],
) -> (Int32, Bool) {
  let key = gauss_explanation_key(pivot, target, literals)
  let mut reused : Int32? = None
  match matrix.explanations.get(key) {
    Some(index) =>
      if index < self.clauses.count &&
        gauss_clause_matches(self.clauses, index, literals) {
        reused = Some(index)
      }
    None => ()
  }
  match reused {
    Some(index) => (index, false)
    None => {
      let clause_index = self.clauses.count
      self.clauses.push_literals(literals, true)
      let lbd = clause_lbd(literals, levels, lbd_mark, lbd_stamp.val)
      lbd_stamp.val += 1
      self.lbds.push(lbd)
      self.live_learnts += 1
      matrix.explanations.set(key, clause_index)
      (clause_index, true)
    }
  }
}

///|
/// 在 CNF 传播不动点后把 GF(2) 矩阵同步到当前赋值，并把消元结果转成解释
/// 子句：单元推导生成 `(¬l_1 ∨ … ∨ ¬l_m ∨ v)` 并按普通学习子句入队（该子句
/// 作为 reason），空行矛盾生成 `(¬l_1 ∨ … ∨ ¬l_m)` 作为冲突子句交给既有
/// 1UIP 分析。所有文字在当前赋值下为假，且子句是原 XOR 组 CNF 编码的推论。
/// 返回（冲突子句下标?, 新增学习子句数）。
///
/// N18 调度：仅当距上次重建已过 `GAUSS_REBUILD_INTERVAL` 次冲突、或 trail
/// 比上次重建时更短（回溯/重启使快照赋值失效）才重建；其余调用直接返回。
/// 解释子句经 `gauss_clause` 去重；Gauss 来源子句与普通学习子句同区存放，
/// 因此 `reduce_learnts` 对非 locked 的 Gauss 子句同样可删除（单元/二值除外）。
fn SearchState::gauss_propagate(
  self : SearchState,
  matrix : GaussMatrix,
  assign : Array[Int32],
  levels : Array[Int32],
  reasons : Array[Int32],
  trail : Array[Int32],
  decision_level : Int32,
  lbd_mark : Array[Int32],
  lbd_stamp : @ref.Ref[Int32],
  conflicts : Int32,
  trail_epoch : Int32,
) -> (Int32?, Int32) {
  let mut added = 0
  self.gauss_calls += 1
  let interval_due = matrix.last_rebuild_conflict < 0 ||
    conflicts - matrix.last_rebuild_conflict >= GAUSS_REBUILD_INTERVAL
  // 任何回溯/重启都会让重建快照里的已赋值变量重新变成未赋值或改值，此时
  // 快照右值不再可信，必须立即重建再生成解释。用单调 trail 代数判断而不是
  // 比较 trail 长度：回溯后 CNF 传播可能把长度补回原值，长度比较会漏判。
  let stale = matrix.last_rebuild_epoch != trail_epoch
  if !interval_due && !stale {
    return (None, 0)
  }
  matrix.rebuild(assign)
  matrix.last_rebuild_conflict = conflicts
  matrix.last_rebuild_epoch = trail_epoch
  self.gauss_rebuilds += 1
  if matrix.inconsistent {
    return (None, 0)
  }
  if matrix.conflict_row >= 0 {
    let row_index = matrix.conflict_row
    let literals = matrix.explanation(row_index, 0, 0, assign)
    if literals.is_empty() {
      // 原 XOR 方程组的组合本身矛盾，与当前赋值无关。
      matrix.inconsistent = true
      return (None, 0)
    }
    let (clause_index, is_new) = self.gauss_clause(
      matrix,
      literals,
      matrix.row_pivot[row_index],
      0,
      levels,
      lbd_mark,
      lbd_stamp,
    )
    self.gauss_conflicts += 1
    if is_new {
      self.gauss_learnts += 1
      added += 1
    } else {
      self.gauss_dedup += 1
    }
    return (Some(clause_index), added)
  }
  let mut conflict : Int32? = None
  let mut row_index = 0
  while row_index < matrix.row_count && conflict is None {
    let target = gauss_mask_single(matrix.row_active[row_index])
    if target != 0 && assign[target - 1] == -1 {
      let value = matrix.row_rhs[row_index]
      let literals = matrix.explanation(row_index, target, value, assign)
      let (clause_index, is_new) = self.gauss_clause(
        matrix,
        literals,
        matrix.row_pivot[row_index],
        target,
        levels,
        lbd_mark,
        lbd_stamp,
      )
      self.gauss_units += 1
      if is_new {
        self.gauss_learnts += 1
        added += 1
        if literals.length() > 1 {
          let retain = self.retain_mode()
          add_watch(
            self.watches,
            negate_lit(literals[0]),
            if retain {
              literals[1]
            } else {
              literals[0]
            },
            clause_index,
          )
          add_watch(
            self.watches,
            negate_lit(literals[1]),
            if retain {
              literals[0]
            } else {
              literals[1]
            },
            clause_index,
          )
        }
      } else {
        self.gauss_dedup += 1
      }
      assign[target - 1] = value
      levels[target - 1] = decision_level
      reasons[target - 1] = clause_index
      trail.push(lit_code(literal(target, negated=value == 0)))
    } else if target != 0 && assign[target - 1] != matrix.row_rhs[row_index] {
      // 重建快照推出的单元已被相反赋值覆盖：解释子句此时完全为假。
      let literals = matrix.explanation(
        row_index,
        target,
        matrix.row_rhs[row_index],
        assign,
      )
      let (clause_index, is_new) = self.gauss_clause(
        matrix,
        literals,
        matrix.row_pivot[row_index],
        target,
        levels,
        lbd_mark,
        lbd_stamp,
      )
      self.gauss_conflicts += 1
      if is_new {
        self.gauss_learnts += 1
        added += 1
      } else {
        self.gauss_dedup += 1
      }
      conflict = Some(clause_index)
    }
    row_index += 1
  }
  (conflict, added)
}

///|
fn solve_internal(
  input : Array[Clause],
  assumptions : Array[Literal],
  budget : Int32,
  deadline~ : Deadline? = None,
  max_learnts~ : Int32 = 20_000,
  ema_alpha~ : Double = 0.0,
  hard_max_learnts~ : Int32 = 0,
  inprocessing~ : Bool = false,
) -> (SolveResult, Statistics, Array[ProofStep], Array[Literal]) raise {
  let trace : Array[ProofStep] = []
  let (result, stats, core) = solve_core(
    input,
    assumptions,
    budget,
    Trace(trace),
    deadline~,
    max_learnts~,
    ema_alpha~,
    hard_max_learnts~,
    inprocessing~,
  )
  (result, stats, trace, core)
}

///|
fn solve_core(
  input : Array[Clause],
  assumptions : Array[Literal],
  budget : Int32,
  proof : ProofOutput,
  deadline~ : Deadline? = None,
  max_learnts~ : Int32 = 20_000,
  ema_alpha~ : Double = 0.0,
  hard_max_learnts~ : Int32 = 0,
  inprocessing~ : Bool = false,
  xor_enabled~ : Bool = false,
) -> (SolveResult, Statistics, Array[Literal]) raise {
  if budget < 0 {
    raise ParseError("budget 必须为非负数")
  }
  if hard_max_learnts < 0 {
    raise ParseError(
      "hard_max_learnts 必须为非负数：\{hard_max_learnts}",
    )
  }
  if ema_alpha.is_nan() || ema_alpha < 0.0 || ema_alpha > 1.0 {
    raise ParseError("ema_alpha 必须在 [0, 1] 内：\{ema_alpha}")
  }
  let (normalized, clauses_max_var) = normalize_clauses(input)
  // proof-safe 预处理：根层单元传播固定赋值、删除被满足子句。纯文字消除
  // 的赋值不是逻辑蕴含，所有路径都保持关闭。预算为 0 表示不启动求解工作，
  // 跳过预处理以保持 `budget=0` 返回 Unknown 的既有语义。
  let pre = if budget == 0 {
    {
      clauses: normalized,
      assignments: [],
      unsat: false,
      removed_clauses: 0,
      removed_literals: 0,
    }
  } else {
    preprocess_normalized(normalized, clauses_max_var, deadline~) catch {
      PpDeadline(reason) => return (Unknown(reason), empty_statistics(), [])
      error => raise error
    }
  }
  let mut max_var = clauses_max_var
  for lit in pre.assignments {
    if lit.variable > max_var {
      max_var = lit.variable
    }
  }
  // 假设变量可能不出现在子句中；统一纳入变量空间，并拒绝非法编号。
  for assumption in assumptions {
    if assumption.variable < 1 {
      raise ParseError("假设包含非法变量编号 \{assumption.variable}")
    }
    if assumption.variable > max_var {
      max_var = assumption.variable
    }
  }
  let mut stats : Statistics = {
    ..empty_statistics(),
    preprocessed_clauses: pre.removed_clauses,
    preprocessed_literals: pre.removed_literals,
  }
  let clauses = pre.clauses
  if pre.unsat {
    // 输入本身含空子句时不计冲突；单元传播导出的矛盾计一次。
    let mut empty_input = false
    for clause in normalized {
      if clause.literals.is_empty() {
        empty_input = true
      }
    }
    if !empty_input {
      stats = { ..stats, conflicts: 1, }
    }
    proof.unsat()
    return (Unsat, stats, [])
  }
  for clause in clauses {
    if clause.literals.is_empty() {
      proof.unsat()
      return (Unsat, stats, [])
    }
  }

  let state = SearchState::new(clauses, max_var, ema_alpha~, inprocessing~)
  let { assign, levels, reasons, watches, trail, qhead, .. } = state
  // 预处理赋值是原公式的逻辑推论，可直接加入根层 trail。
  for lit in pre.assignments {
    assign[lit.variable - 1] = if lit.negated { 0 } else { 1 }
    trail.push(lit_code(lit))
  }
  qhead.val = trail.length()

  let mut clause_index = 0
  let store = state.clauses
  while clause_index < store.count {
    let base = store.offsets[clause_index]
    let length = store.lengths[clause_index]
    if length == 1 {
      let code = store.literals[base]
      let value = if code % 2 == 1 { 0 } else { 1 }
      let v = code / 2 - 1
      let old = assign[v]
      if old != -1 && old != value {
        proof.unsat()
        return (Unsat, stats, [])
      }
      if old == -1 {
        assign[v] = value
        levels[v] = 0
        reasons[v] = clause_index
        trail.push(code)
      }
    } else {
      let retain = state.retain_mode()
      watches.push_code(
        store.literals[base] ^ 1,
        clause_index,
        if retain {
          store.literals[base + 1]
        } else {
          store.literals[base]
        },
      )
      watches.push_code(
        store.literals[base + 1] ^ 1,
        clause_index,
        if retain {
          store.literals[base]
        } else {
          store.literals[base + 1]
        },
      )
    }
    clause_index += 1
  }
  let (result, stats, core) = state.search(
    ModelInput::RawClauses(input),
    assumptions,
    budget,
    proof,
    stats,
    deadline~,
    max_learnts~,
    hard_max_learnts~,
    model_max=max_var,
    xor_enabled~,
  )
  // N18：只在真正检测到 XOR 组（建了矩阵）时输出 Gauss 调试统计；无 XOR 组
  // 的实例不产生任何额外输出，也不进入该分支。
  if state.gauss_active {
    eprintln(
      "c gauss rebuilds=\{state.gauss_rebuilds} units=\{state.gauss_units} conflicts=\{state.gauss_conflicts} learnts=\{state.gauss_learnts} dedup=\{state.gauss_dedup} fallbacks=\{state.gauss_fallbacks} calls=\{state.gauss_calls}",
    )
  }
  (result, stats, core)
}

///|
fn solve_bounded(
  input : Array[Clause],
  budget : Int32,
  deadline~ : Deadline?,
  max_learnts~ : Int32,
  ema_alpha~ : Double = 0.0,
  hard_max_learnts~ : Int32 = 0,
  inprocessing~ : Bool = false,
) -> (SolveResult, Statistics) raise {
  // N18 说明：有界预处理路径（`solve_bounded`）不透传 `xor_enabled`，即
  // 保持 XOR/Gauss 关闭。该路径用消元变量重建模型，预处理后的句子集不再是
  // 原 CNF 的完整 XOR 组编码，直接建矩阵会改变原语义；显式文档化这一选择，
  // 不修改既有行为（`solve_core` 的 `xor_enabled` 默认 false）。
  // 参数校验必须先于空子句、预处理超时与预处理 UNSAT 等提前返回；
  // 否则有界预处理会绕过负硬上限检查并错误地返回 Unsat/Unknown。
  if hard_max_learnts < 0 {
    raise ParseError(
      "hard_max_learnts 必须为非负数：\{hard_max_learnts}",
    )
  }
  if ema_alpha.is_nan() || ema_alpha < 0.0 || ema_alpha > 1.0 {
    raise ParseError("ema_alpha 必须在 [0, 1] 内：\{ema_alpha}")
  }
  let (normalized, max_var) = normalize_clauses(input)
  // 显式空子句无需启动预处理，已构成 UNSAT 结论。
  for clause in normalized {
    if clause.literals.is_empty() {
      return (Unsat, empty_statistics())
    }
  }
  let reduced = preprocess_bounded_normalized(normalized, max_var, deadline~) catch {
    PpDeadline(reason) => return (Unknown(reason), empty_statistics())
    error => raise error
  }
  let stats = {
    ..empty_statistics(),
    preprocessed_clauses: reduced.removed_clauses,
    preprocessed_literals: reduced.removed_literals,
    eliminated_variables: reduced.eliminations.length(),
  }
  if reduced.unsat {
    return (Unsat, { ..stats, conflicts: 1, })
  }
  if deadline_reason(deadline) is Some(reason) {
    return (Unknown(reason), stats)
  }
  let (result, search_stats, _) = solve_core(
    reduced.clauses,
    [],
    budget,
    NoProof,
    deadline~,
    max_learnts~,
    ema_alpha~,
    hard_max_learnts~,
    inprocessing~,
  )
  let stats = combine_statistics(stats, search_stats)
  match result {
    Sat(partial) => {
      let model = reconstruct_preprocessed_model(reduced, partial)
      validate_model(input, model)
      (Sat(model), stats)
    }
    _ => (result, stats)
  }
}

///|
/// 会话之间保留根层传播状态、学习子句、watch 和变量选择状态。
priv struct SearchState {
  clauses : ClauseStore
  mut lbds : Array[Int32]
  mut first_learnt : Int32
  mut original_count : Int32
  mut live_learnts : Int32
  assign : Array[Int32]
  levels : Array[Int32]
  reasons : Array[Int32]
  activity : Array[Double]
  saved : Array[Bool]
  watches : WatchTable
  trail : Array[Int32]
  qhead : @ref.Ref[Int32]
  order : VarHeap
  inactive : Array[Int32]
  mut active_limit : Int32
  mut root_length : Int32
  mut variable_inc : Double
  mut ema_alpha : Double
  /// 搜索期 proof-safe 化简开关；默认关闭，关闭时热路径不进入任何新分支。
  mut inprocessing : Bool
  /// N18 Gauss 统计与调度：仅在检测到 XOR 组（建了矩阵）时非零/启用。
  mut gauss_active : Bool
  mut gauss_rebuilds : Int32
  mut gauss_units : Int32
  mut gauss_conflicts : Int32
  mut gauss_learnts : Int32
  mut gauss_dedup : Int32
  mut gauss_fallbacks : Int32
  mut gauss_calls : Int32
  /// 每次 cancel_until 增加的 trail 代数；Gauss 快照按代数失效。
  mut trail_epoch : Int32
}

///|

///|
/// 大公式沿用激进删除与小学习库（传播成本已占主导）；小公式保留最新 20000 条
/// 学习子句并启用 blocker 快路径。阈值取原始子句数。
fn SearchState::retain_mode(self : SearchState) -> Bool {
  self.original_count <= 20_000
}

///|
fn SearchState::new(
  clauses : Array[Clause],
  max_var : Int32,
  ema_alpha~ : Double = 0.0,
  inprocessing~ : Bool = false,
) -> SearchState {
  let state : SearchState = {
    clauses: ClauseStore::from_clauses(clauses),
    lbds: Array::make(clauses.length(), 0),
    first_learnt: clauses.length(),
    original_count: clauses.length(),
    live_learnts: 0,
    assign: [],
    levels: [],
    reasons: [],
    activity: [],
    saved: [],
    watches: WatchTable::new(max_var),
    trail: [],
    qhead: @ref.Ref(0),
    order: var_heap_new(0),
    inactive: [],
    active_limit: max_var,
    root_length: 0,
    variable_inc: 1.0,
    ema_alpha,
    inprocessing,
    gauss_active: false,
    gauss_rebuilds: 0,
    gauss_units: 0,
    gauss_conflicts: 0,
    gauss_learnts: 0,
    gauss_dedup: 0,
    gauss_fallbacks: 0,
    gauss_calls: 0,
    trail_epoch: 0,
  }
  state.grow(max_var)
  state
}

///|
/// 追加原句前把学习子句整体右移，保持 `[0, first_learnt)` 全是原句。
/// 返回新原句区的起始下标；watch 与原因链同步平移。
fn SearchState::reserve_originals(self : SearchState, count : Int32) -> Int32 {
  let start = self.original_count
  if count == 0 {
    return start
  }
  let old_len = self.clauses.count
  self.clauses.insert_gap(start, count)
  let lbds = Array::make(old_len + count, 0)
  let mut i = 0
  while i < start {
    lbds[i] = self.lbds[i]
    i += 1
  }
  while i < old_len {
    lbds[i + count] = self.lbds[i]
    i += 1
  }
  self.watches.for_each(fn(list) {
    let mut i = 0
    while i < list.length() {
      if list[i] >= start {
        list[i] += count
      }
      i += 2
    }
  })
  for i in 0..<self.reasons.length() {
    if self.reasons[i] >= start {
      self.reasons[i] += count
    }
  }
  self.lbds = lbds
  self.original_count = start + count
  self.first_learnt = self.original_count
  start
}

///|
fn SearchState::grow(self : SearchState, max_var : Int32) -> Unit {
  self.watches.grow(max_var)
  for index in self.assign.length()..<max_var {
    self.assign.push(-1)
    self.levels.push(0)
    self.reasons.push(-1)
    self.activity.push(0.0)
    self.saved.push(false)
    self.order.position.push(-1)
    self.order.present.push(false)
    var_heap_insert(self.activity, self.order, index + 1)
  }
}

///|
fn SearchState::activate(self : SearchState, max_var : Int32) -> Unit {
  self.grow(max_var)
  if max_var > self.active_limit {
    let mut write = 0
    for v in self.inactive {
      if v <= max_var {
        var_heap_insert(self.activity, self.order, v)
      } else {
        self.inactive[write] = v
        write += 1
      }
    }
    self.inactive.truncate(write)
  }
  self.active_limit = max_var
}

///|
fn SearchState::cancel_to_root(self : SearchState) -> Unit {
  cancel_until(
    self.root_length,
    self.trail,
    self.levels,
    self.reasons,
    self.assign,
    self.saved,
    self.qhead,
    self.activity,
    self.order,
  )
}

///|
fn SearchState::reduce(
  self : SearchState,
  protect : Int32,
  proof : ProofOutput,
  limit : Int32,
  between_calls~ : Bool = false,
  aggressive~ : Bool = false,
  retain~ : Bool = true,
) -> Int32 raise {
  let removed = reduce_learnts(
    self.clauses,
    self.lbds,
    self.watches,
    self.reasons,
    self.first_learnt,
    protect,
    proof,
    limit~,
    between_calls~,
    aggressive~,
    retain~,
  )
  self.live_learnts -= removed
  removed
}

///|
/// 在决策层 0 执行一遍 proof-safe inprocessing；只删学习子句，不改原句区。
fn SearchState::inprocess(
  self : SearchState,
  protect : Int32,
  proof : ProofOutput,
) -> Int32 raise {
  let removed = inprocessing_learned(
    self.clauses,
    self.lbds,
    self.watches,
    self.assign,
    self.levels,
    self.reasons,
    self.first_learnt,
    protect,
    proof,
  )
  self.live_learnts -= removed
  removed
}

///|
fn SearchState::search(
  self : SearchState,
  input : ModelInput,
  assumptions : Array[Literal],
  budget : Int32,
  proof : ProofOutput,
  initial_stats : Statistics,
  deadline~ : Deadline?,
  max_learnts~ : Int32,
  hard_max_learnts~ : Int32 = 0,
  model_max~ : Int32,
  xor_enabled~ : Bool = false,
) -> (SolveResult, Statistics, Array[Literal]) raise {
  let ema_alpha = self.ema_alpha
  let {
    clauses,
    assign,
    levels,
    reasons,
    activity,
    saved,
    watches,
    trail,
    qhead,
    order,
    ..
  } = self
  let max_var = assign.length()
  let mut stats = { ..initial_stats, peak_learnt_clauses: self.live_learnts, }
  let seen = Array::make(max_var, false)
  let lbd_mark = Array::make(max_var + 1, 0)
  let lbd_stamp : @ref.Ref[Int32] = @ref.Ref(1)
  let boundaries = [0]
  let mut decision_level = 0
  let mut restart_index = 1
  let mut next_restart = 100
  let mut next_cleanup = 500
  // Glucose 风格动态重启使用最近 50 条学习子句的 LBD。
  let lbd_window = Array::make(50, 0)
  let mut lbd_window_pos = 0
  let mut lbd_window_count = 0
  let mut lbd_window_sum = 0
  let mut lbd_total = 0L
  let mut next_deadline_check = 1
  let mut next_decision_check = 4096
  // XOR 传播只在非证明路径启用：NoProof 是非证明输出的唯一取值。
  // 证明/DRUP 路径不得引入未记录推导，因此保持原有语义。
  let xor_groups = match proof {
    NoProof =>
      if xor_enabled && XOR_PROPAGATION_ENABLED {
        detect_xor_groups(clauses, max_var)
      } else {
        []
      }
    _ => []
  }
  // 搜索期 proof-safe 化简的确定性触发点；只在开关打开时读取。
  let mut next_inprocessing = 1000

  let root_conflict = propagate(
    watches,
    clauses,
    assign,
    levels,
    reasons,
    trail,
    qhead,
    0,
    self.retain_mode(),
  )
  stats = { ..stats, propagations: stats.propagations + 1, }
  boundaries[0] = trail.length()
  self.root_length = boundaries[0]
  if root_conflict is Some(_) {
    stats = { ..stats, conflicts: stats.conflicts + 1, }
    proof.unsat()
    return (Unsat, stats, [])
  }
  // N17：非证明路径在根层传播后由检测到的 XOR 组建立 GF(2) 矩阵。
  // 只有真正检测到完整 XOR 组时才分配矩阵；无 XOR 组时零额外状态。
  let gauss_matrix = match proof {
    NoProof =>
      if xor_enabled && XOR_GAUSS_ENABLED {
        let groups = detect_xor_groups(
          clauses,
          max_var,
          first_learnt=self.first_learnt,
        )
        if groups.is_empty() {
          None
        } else {
          self.gauss_active = true
          Some(gauss_build(groups, max_var))
        }
      } else {
        None
      }
    _ => None
  }

  // 每个循环处理一轮传播/冲突/决策；SearchStep 使非终止循环的返回类型明确。
  let running = true
  while running {
    stats = { ..stats, propagations: stats.propagations + 1, }
    let conflict = propagate(
      watches,
      clauses,
      assign,
      levels,
      reasons,
      trail,
      qhead,
      decision_level,
      self.retain_mode(),
    )
    // XOR/Gauss 消元在普通传播不动点后运行：矩阵同步到当前赋值，单元推导
    // 以解释子句为 reason 入队，矛盾行作为冲突子句回到既有分析流程。
    let xor_conflict = if conflict is Some(_) {
      conflict
    } else {
      match gauss_matrix {
        Some(matrix) => {
          let (gauss_conflict, added) = self.gauss_propagate(
            matrix,
            assign,
            levels,
            reasons,
            trail,
            decision_level,
            lbd_mark,
            lbd_stamp,
            stats.conflicts,
            self.trail_epoch,
          )
          if matrix.inconsistent {
            // GF(2) 方程组的组合本身矛盾（与赋值无关），原 CNF 必然 UNSAT。
            stats = { ..stats, conflicts: stats.conflicts + 1, }
            proof.unsat()
            return (Unsat, stats, [])
          }
          if added > 0 {
            stats = {
              ..stats,
              learnt_clauses: stats.learnt_clauses + added,
              peak_learnt_clauses: stats.peak_learnt_clauses.max(
                self.live_learnts,
              ),
            }
          }
          gauss_conflict
        }
        None =>
          xor_propagate_batch(
            xor_groups, clauses, assign, levels, reasons, trail, decision_level,
          )
      }
    }
    // 根层学习子句可能推出更多永久赋值。进入下一决策层前更新边界。
    if decision_level == 0 {
      boundaries[0] = trail.length()
      self.root_length = boundaries[0]
    }
    // 决策层 0 每 1000 次冲突执行一遍 proof-safe 化简。关闭时不进入该分支，
    // 不读取计数器，也不改变任何既有统计与证明输出。
    if self.inprocessing &&
      decision_level == 0 &&
      stats.conflicts >= next_inprocessing {
      let protect = if clauses.count > self.first_learnt {
        clauses.count - 1
      } else {
        -1
      }
      let removed = self.inprocess(protect, proof)
      if removed > 0 {
        stats = { ..stats, deleted_clauses: stats.deleted_clauses + removed, }
      }
      while stats.conflicts >= next_inprocessing {
        next_inprocessing += 1000
      }
    }
    let step : SearchStep = match xor_conflict {
      Some(ci) => {
        if decision_level == 0 {
          stats = { ..stats, conflicts: stats.conflicts + 1, }
          proof.unsat()
          // 根层冲突说明原公式本身 UNSAT，与假设无关，核心为空集。
          return (Unsat, stats, [])
        }
        stats = { ..stats, conflicts: stats.conflicts + 1, }
        if stats.conflicts > budget {
          return (Unknown("冲突预算 \{budget} 已耗尽"), stats, [])
        }
        if stats.conflicts >= next_deadline_check {
          next_deadline_check = stats.conflicts + 16
          match deadline_reason(deadline) {
            Some(reason) => return (Unknown(reason), stats, [])
            None => ()
          }
        }
        let (learnt, backtrack_level) = analyze(
          ci,
          clauses,
          levels,
          reasons,
          trail,
          seen,
          activity,
          order,
          self.variable_inc,
          ema_alpha,
          decision_level,
        )
        // 硬上限在加入新学习子句前检查：先按现有策略精简学习库；若锁定
        // 子句等原因导致仍无法降到上限以下，则不加入该子句并返回 Unknown。
        // 默认 0 关闭该路径，不改变任何既有统计与证明输出。
        if hard_max_learnts > 0 && self.live_learnts >= hard_max_learnts {
          let removed = self.reduce(
            -1,
            proof,
            hard_max_learnts,
            aggressive=true,
          )
          stats = { ..stats, deleted_clauses: stats.deleted_clauses + removed, }
          if self.live_learnts >= hard_max_learnts {
            return (
              Unknown("学习库硬上限 \{hard_max_learnts} 已到达"),
              stats,
              [],
            )
          }
        }
        // LBD 必须在回溯清空 levels 之前计算。
        let new_lbd = clause_lbd(learnt, levels, lbd_mark, lbd_stamp.val)
        lbd_stamp.val += 1
        // 滑动窗口只统计学习子句的 LBD；窗口满后逐条比较近期与全局均值。
        lbd_total += new_lbd.to_int64()
        lbd_window_sum += new_lbd
        if lbd_window_count == 50 {
          lbd_window_sum -= lbd_window[lbd_window_pos]
        }
        lbd_window[lbd_window_pos] = new_lbd
        lbd_window_pos += 1
        if lbd_window_pos == 50 {
          lbd_window_pos = 0
        }
        if lbd_window_count < 50 {
          lbd_window_count += 1
        }
        // EMA 模式下活动度本身有界，保留经典 VSIDS 的增量增长与缩放路径
        // 只在 alpha=0 时执行，确保默认统计逐字段不变。
        if ema_alpha == 0.0 {
          self.variable_inc /= 0.95
          if self.variable_inc > 1.0e100 {
            let mut i = 0
            while i < max_var {
              activity[i] *= 1.0e-100
              i += 1
            }
            self.variable_inc *= 1.0e-100
          }
        }
        // 目标层的赋值必须保留，撤销从下一层的起点开始。
        cancel_until(
          boundaries[backtrack_level + 1],
          trail,
          levels,
          reasons,
          assign,
          saved,
          qhead,
          activity,
          order,
        )
        self.trail_epoch += 1
        // 回溯后必须丢弃高于目标层的决策层边界；否则下一次决策会把
        // 新边界追加到错误的数组下标，后续回溯会弹错 trail 位置。
        while boundaries.length() > backtrack_level + 1 {
          boundaries.pop() |> ignore
        }
        decision_level = backtrack_level
        let new_index = self.clauses.count
        self.clauses.push_literals(learnt, true)
        self.lbds.push(new_lbd)
        self.live_learnts += 1
        proof.learn(learnt)
        stats = {
          ..stats,
          learnt_clauses: stats.learnt_clauses + 1,
          peak_learnt_clauses: stats.peak_learnt_clauses.max(self.live_learnts),
        }
        if learnt.length() > 1 {
          let retain = self.retain_mode()
          add_watch(
            watches,
            negate_lit(learnt[0]),
            if retain {
              learnt[1]
            } else {
              learnt[0]
            },
            new_index,
          )
          add_watch(
            watches,
            negate_lit(learnt[1]),
            if retain {
              learnt[0]
            } else {
              learnt[1]
            },
            new_index,
          )
        }
        // unit 和 asserting literal 均在回溯后入 trail；unit 明确使用 level 0。
        enqueue_learnt(
          learnt, assign, levels, reasons, trail, decision_level, new_index,
        )
        let luby_restart = stats.conflicts >= next_restart
        let lbd_restart = decision_level > 0 &&
          stats.conflicts >= 100 &&
          lbd_window_count == 50 &&
          // 近期均值 * 0.7 > 全局均值，等价于下面的整数交叉相乘。
          7L * lbd_window_sum.to_int64() * stats.learnt_clauses.to_int64() >
          500L * lbd_total
        if decision_level > 0 && (luby_restart || lbd_restart) {
          cancel_until(
            boundaries[0],
            trail,
            levels,
            reasons,
            assign,
            saved,
            qhead,
            activity,
            order,
          )
          self.trail_epoch += 1
          while boundaries.length() > 1 {
            boundaries.pop() |> ignore
          }
          decision_level = 0
          stats = { ..stats, restarts: stats.restarts + 1, }
          if lbd_restart {
            // Glucose 触发后清空窗口，避免旧样本在重启后继续推高均值。
            lbd_window_count = 0
            lbd_window_pos = 0
            lbd_window_sum = 0
          }
          // 任意重启都把 Luby 截止点上推，确保 Glucose 提前重启后不会被旧的
          // Luby 截止点立即重复触发。
          restart_index += 1
          next_restart = stats.conflicts + 100 * luby(2, restart_index)
          // 小公式保留最新 20000 条学习子句，只在超过软上限时精简；大公式
          // 沿用“每 500 次冲突例行精简”的激进策略，避免传播被大学习库拖慢。
          let retain = self.retain_mode()
          if (max_learnts >= 0 && self.live_learnts > max_learnts) ||
            (!retain && stats.conflicts >= next_cleanup) {
            let removed = self.reduce(new_index, proof, max_learnts, retain~)
            stats = {
              ..stats,
              deleted_clauses: stats.deleted_clauses + removed,
            }
            if !retain {
              next_cleanup = stats.conflicts + 500
            }
          }
        } else if decision_level == 0 &&
          (self.retain_mode() || stats.conflicts >= next_cleanup) &&
          (
            (max_learnts >= 0 && self.live_learnts > max_learnts) ||
            (hard_max_learnts > 0 && self.live_learnts >= hard_max_learnts)
          ) {
          let limit = if hard_max_learnts > 0 &&
            (max_learnts < 0 || hard_max_learnts <= max_learnts) {
            hard_max_learnts
          } else {
            max_learnts
          }
          let removed = self.reduce(
            new_index,
            proof,
            limit,
            aggressive=hard_max_learnts > 0 && limit == hard_max_learnts,
            retain=self.retain_mode(),
          )
          stats = { ..stats, deleted_clauses: stats.deleted_clauses + removed, }
          next_cleanup = stats.conflicts + 500
        }
        Continue
      }
      None =>
        if qhead.val < trail.length() {
          // XOR 批处理刚写入的赋值先由 CNF 传播消费，再进入下一次决策。
          Continue
        } else if decision_level < assumptions.length() {
          // 假设阶段：按给定顺序把假设作为决策文字放入连续决策层。
          let assumption = assumptions[decision_level]
          let v = assumption.variable - 1
          let wanted = if assumption.negated { 0 } else { 1 }
          boundaries.push(trail.length())
          decision_level += 1
          if assign[v] == -1 {
            assign[v] = wanted
            levels[v] = decision_level
            reasons[v] = -1
            trail.push(lit_code(assumption))
          } else if assign[v] != wanted {
            // 假设被已有赋值证伪：提取导致冲突的假设子集。
            let core = analyze_final(
              assumption,
              clauses,
              levels,
              reasons,
              trail,
              seen,
              boundaries[0],
            )
            proof.unsat()
            return (Unsat, stats, core)
          }
          // 假设已经为真时建立空决策层，保持“假设下标 = 决策层”的对应关系。
          Continue
        } else {
          // GF(2) 自由变量优先：先固定线性方程组的非主元变量，消元随即确定
          // 全部主元，使 XOR 约束尽早参与传播。无矩阵时退回常规 VSIDS。
          let mut chosen = 0
          match gauss_matrix {
            Some(matrix) => chosen = matrix.first_free_unassigned(assign)
            None => ()
          }
          while chosen == 0 {
            match var_heap_pop(activity, order) {
              Some(v) =>
                if v > model_max {
                  self.inactive.push(v)
                } else if assign[v - 1] == -1 {
                  // GF(2) 主元变量由消元唯一确定，搜索不再对其决策；一旦其行
                  // 的自由变量全部赋值，`gauss_propagate` 会推出它。
                  let blocked = match gauss_matrix {
                    Some(matrix) => matrix.has_pivot(v)
                    None => false
                  }
                  if !blocked {
                    chosen = v
                    break
                  }
                }
              None => break
            }
          }
          if chosen == 0 {
            // N18 防御：堆里只剩未赋值主元时（批量重建下矩阵快照可能滞后），
            // 回退为普通决策，直接选编号最小的未赋值主元并计数，避免把
            // 未赋值变量当作 false 输出 SAT 模型。
            match gauss_matrix {
              Some(matrix) => {
                let mut v = 1
                while v <= model_max {
                  if assign[v - 1] == -1 && matrix.has_pivot(v) {
                    chosen = v
                    self.gauss_fallbacks += 1
                    break
                  }
                  v += 1
                }
              }
              None => ()
            }
          }
          if chosen == 0 {
            let model : Array[Literal] = []
            let mut i = 0
            while i < model_max {
              model.push(
                if assign[i] == 1 {
                  literal(i + 1)
                } else {
                  literal(i + 1, negated=true)
                },
              )
              i += 1
            }
            match input {
              RawClauses(raw) => validate_model(raw, model)
              PackedClauses(store) => validate_model_packed(store, model)
            }
            for assumption in assumptions {
              let expected = if assumption.negated { 0 } else { 1 }
              if assign[assumption.variable - 1] != expected {
                raise ParseError("内部错误：模型不满足假设")
              }
            }
            return (Sat(model), stats, [])
          }
          boundaries.push(trail.length())
          decision_level += 1
          let v = chosen - 1
          let use_negative = saved[v]
          assign[v] = if use_negative { 0 } else { 1 }
          levels[v] = decision_level
          reasons[v] = -1
          trail.push(lit_code(literal(chosen, negated=use_negative)))
          stats = { ..stats, decisions: stats.decisions + 1, }
          // 没有冲突的决策密集型搜索也需要响应截止时间。
          if stats.decisions >= next_decision_check {
            next_decision_check = stats.decisions + 4096
            match deadline_reason(deadline) {
              Some(reason) => return (Unknown(reason), stats, [])
              None => ()
            }
          }
          Continue
        }
    }
    match step {
      Continue => continue
    }
  }
  (Unknown("内部求解器终止"), stats, [])
}

///|
priv enum SearchStep {
  Continue
}
