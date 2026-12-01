///|
/// 顺序 watched-literal CDCL 内核。watch 表以“已为 true 的 trail code”为键，
/// 表项是被监视文字取反后会触发处理的子句下标。
fn lit_value(assign : Array[Int32], lit : Literal) -> Int32 {
  let value = assign[lit.variable - 1]
  if value == -1 {
    0
  } else if lit.negated {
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
/// key 是使被监视文字变 false 的 true code，即被监视文字取反后的 code。
fn add_watch(
  watches : @hashmap.HashMap[Int32, Array[Int32]],
  lit : Literal,
  clause_index : Int32,
) -> Unit {
  watches.get_or_init(lit_code(lit), fn() { [] }).push(clause_index)
}

///|
fn propagate(
  watches : @hashmap.HashMap[Int32, Array[Int32]],
  clauses : Array[Clause],
  assign : Array[Int32],
  levels : Array[Int32],
  reasons : Array[Int32],
  trail : Array[Int32],
  qhead : @ref.Ref[Int32],
  level : Int32,
) -> Int32? {
  while qhead.val < trail.length() {
    let code = trail[qhead.val]
    qhead.val += 1
    guard watches.get(code) is Some(list) else { continue }
    let mut read = 0
    let mut write = 0
    while read < list.length() {
      let ci = list[read]
      read += 1
      let clause = clauses[ci]
      if clause.literals.length() < 2 {
        continue
      }
      let l0 = clause.literals[0]
      let l1 = clause.literals[1]
      let l0_false = lit_code(negate_lit(l0)) == code
      let l1_false = lit_code(negate_lit(l1)) == code
      if l0_false == l1_false {
        continue
      }
      let false_side = if l0_false { 0 } else { 1 }
      let other = if l0_false { l1 } else { l0 }
      if lit_value(assign, other) == 1 {
        list[write] = ci
        write += 1
        continue
      }

      let mut replacement = -1
      let mut k = 2
      while k < clause.literals.length() {
        // 标准两 watch 不变量：false 不迁移，true 和 undefined 可迁移。
        if lit_value(assign, clause.literals[k]) != -1 {
          replacement = k
          break
        }
        k += 1
      }
      if replacement >= 0 {
        let new_lit = clause.literals[replacement]
        clause.literals[false_side] = new_lit
        clause.literals[replacement] = if false_side == 0 { l0 } else { l1 }
        add_watch(watches, negate_lit(new_lit), ci)
      } else {
        list[write] = ci
        write += 1
        let value = lit_value(assign, other)
        if value == -1 {
          while read < list.length() {
            list[write] = list[read]
            read += 1
            write += 1
          }
          while list.length() > write {
            ignore(list.pop())
          }
          return Some(ci)
        }
        if value == 0 {
          let v = other.variable - 1
          assign[v] = if other.negated { 0 } else { 1 }
          levels[v] = level
          reasons[v] = ci
          trail.push(lit_code(other))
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
/// 第一 UIP 分析。所有登记的 seen 变量，包括异常路径，均在返回前清 false。
fn analyze(
  conflict : Int32,
  clauses : Array[Clause],
  levels : Array[Int32],
  reasons : Array[Int32],
  trail : Array[Int32],
  seen : Array[Bool],
  activity : Array[Double],
  order : VarHeap,
  increment : Double,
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
    for q in clauses[ci].literals {
      if lit_code(q) == p_code {
        continue
      }
      let v = q.variable - 1
      if seen[v] || levels[v] == 0 {
        continue
      }
      seen[v] = true
      to_clear.push(v)
      var_heap_bump(activity, order, q.variable, increment)
      if levels[v] == level {
        path_count += 1
      } else {
        learnt.push(q)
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
  for v in to_clear {
    seen[v] = false
  }

  learnt[0] = negate_lit(literal_from_code(p_code))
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
/// 在重启后的根层精简学习库，保留原顺序并重映射 watch 与赋值原因。
fn reduce_learnts(
  clauses : Array[Clause],
  lbds : Array[Int32],
  watches : @hashmap.HashMap[Int32, Array[Int32]],
  reasons : Array[Int32],
  first_learnt : Int32,
  protect : Int32,
  proof : ProofOutput,
) -> Int32 raise {
  let old_count = clauses.length()
  let remap = Array::make(old_count - first_learnt, -1)
  for reason in reasons {
    if reason >= first_learnt {
      // 暂用非负值记录仍被原因链引用的子句。
      remap[reason - first_learnt] = reason
    }
  }
  let mut kept = first_learnt
  for ci in first_learnt..<old_count {
    let clause = clauses[ci]
    if ci != protect &&
      clause.literals.length() > 2 &&
      lbds[ci] > 4 &&
      remap[ci - first_learnt] == -1 {
      proof.delete(clause.literals)
    } else {
      remap[ci - first_learnt] = kept
      if ci != kept {
        clauses[kept] = clause
        lbds[kept] = lbds[ci]
      }
      kept += 1
    }
  }
  if kept == old_count {
    return 0
  }
  for list in watches.values() {
    let mut write = 0
    for ci in list {
      let next = if ci < first_learnt { ci } else { remap[ci - first_learnt] }
      if next >= 0 {
        list[write] = next
        write += 1
      }
    }
    let old_length = list.length()
    list.truncate(write)
    if write < old_length / 2 {
      list.shrink_to_fit()
    }
  }
  for i, reason in reasons {
    if reason >= first_learnt {
      reasons[i] = remap[reason - first_learnt]
    }
  }
  clauses.truncate(kept)
  lbds.truncate(kept)
  if kept - first_learnt < remap.length() / 2 {
    clauses.shrink_to_fit()
    lbds.shrink_to_fit()
  }
  old_count - kept
}

///|
/// 假设核心提取。`falsified` 是当前赋值下为假的假设，返回一组同样会导致
/// 冲突的假设子集（不一定最小）。从被证伪文字出发沿蕴含图反向遍历：
/// 遇到无原因的决策文字就把它加入核心，遇到有原因的文字就标记其原因子句
/// 中仍处于决策层的文字。只遍历根层以上的 trail。
fn analyze_final(
  falsified : Literal,
  clauses : Array[Clause],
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
        let clause = clauses[reason]
        for q in clause.literals {
          if q.variable != v + 1 && levels[q.variable - 1] > 0 {
            seen[q.variable - 1] = true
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
fn solve_internal(
  input : Array[Clause],
  assumptions : Array[Literal],
  budget : Int32,
  deadline~ : Deadline? = None,
) -> (SolveResult, Statistics, Array[ProofStep], Array[Literal]) raise {
  let trace : Array[ProofStep] = []
  let (result, stats, core) = solve_core(
    input,
    assumptions,
    budget,
    Trace(trace),
    deadline~,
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
) -> (SolveResult, Statistics, Array[Literal]) raise {
  if budget < 0 {
    raise ParseError("budget 必须为非负数")
  }
  let (clauses, clauses_max_var) = normalize_clauses(input)
  let mut max_var = clauses_max_var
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
    decisions: 0,
    propagations: 0,
    conflicts: 0,
    restarts: 0,
    learnt_clauses: 0,
    deleted_clauses: 0,
    peak_learnt_clauses: 0,
  }
  for clause in clauses {
    if clause.literals.is_empty() {
      proof.unsat()
      return (Unsat, stats, [])
    }
  }

  let first_learnt = clauses.length()
  let lbds = Array::make(first_learnt, 0)
  let lbd_mark = Array::makei(max_var + 1, fn(_) { 0 })
  let mut lbd_stamp : Int32 = 1
  let assign = Array::makei(max_var, fn(_) { -1 })
  let levels = Array::makei(max_var, fn(_) { 0 })
  let reasons = Array::makei(max_var, fn(_) { -1 })
  let seen = Array::makei(max_var, fn(_) { false })
  let activity = Array::makei(max_var, fn(_) { 0.0 })
  let saved = Array::makei(max_var, fn(_) { false })
  let watches : @hashmap.HashMap[Int32, Array[Int32]] = @hashmap.HashMap([])
  let trail : Array[Int32] = []
  // 根 unit 先入 trail；每次完成根层传播，都更新不可回溯的前缀。
  let boundaries : Array[Int32] = [0]
  let qhead = @ref.Ref(0)
  let mut decision_level = 0
  let mut variable_inc = 1.0
  let mut restart_index : Int32 = 1
  let mut next_restart : Int32 = 100
  let mut next_cleanup : Int32 = 500
  // 墙钟检查按冲突数和决策数节流，避免每次循环都读取时钟。
  let mut next_deadline_check : Int32 = 1
  let mut next_decision_check : Int32 = 4096

  let mut clause_index = 0
  for clause in clauses {
    if clause.literals.length() == 1 {
      let lit = clause.literals[0]
      let value = if lit.negated { 0 } else { 1 }
      let old = assign[lit.variable - 1]
      if old != -1 && old != value {
        proof.unsat()
        return (Unsat, stats, [])
      }
      if old == -1 {
        let v = lit.variable - 1
        assign[v] = value
        levels[v] = 0
        reasons[v] = clause_index
        trail.push(lit_code(lit))
      }
    } else {
      add_watch(watches, negate_lit(clause.literals[0]), clause_index)
      add_watch(watches, negate_lit(clause.literals[1]), clause_index)
    }
    clause_index += 1
  }
  // 先完成根层传播，再固定根边界；否则回溯到 0 会删除根层蕴含赋值。
  let root_conflict = propagate(
    watches, clauses, assign, levels, reasons, trail, qhead, 0,
  )
  stats = { ..stats, propagations: stats.propagations + 1, }
  if root_conflict is Some(_) {
    stats = { ..stats, conflicts: stats.conflicts + 1, }
    proof.unsat()
    return (Unsat, stats, [])
  }
  boundaries[0] = trail.length()

  // 搜索开始前把所有变量放入 VSIDS 堆。全零活动度时堆序等价于按编号升序。
  let order = var_heap_new(max_var)
  let mut seed_var : Int32 = 1
  while seed_var <= max_var {
    var_heap_insert(activity, order, seed_var)
    seed_var += 1
  }

  // 每个循环处理一轮传播/冲突/决策；SearchStep 使非终止循环的返回类型明确。
  let running = true
  while running {
    stats = { ..stats, propagations: stats.propagations + 1, }
    let conflict = propagate(
      watches, clauses, assign, levels, reasons, trail, qhead, decision_level,
    )
    // 根层学习子句可能推出更多永久赋值。进入下一决策层前更新边界。
    if decision_level == 0 {
      boundaries[0] = trail.length()
    }
    let step : SearchStep = match conflict {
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
          next_deadline_check = stats.conflicts + 256
          match deadline_reason(deadline) {
            Some(reason) => return (Unknown(reason), stats, [])
            None => ()
          }
        }
        let (learnt, backtrack_level) = analyze(
          ci, clauses, levels, reasons, trail, seen, activity, order, variable_inc,
          decision_level,
        )
        // LBD 必须在回溯清空 levels 之前计算。
        let new_lbd = clause_lbd(learnt, levels, lbd_mark, lbd_stamp)
        lbd_stamp += 1
        variable_inc /= 0.95
        if variable_inc > 1.0e100 {
          let mut i = 0
          while i < max_var {
            activity[i] *= 1.0e-100
            i += 1
          }
          variable_inc *= 1.0e-100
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
        // 回溯后必须丢弃高于目标层的决策层边界；否则下一次决策会把
        // 新边界追加到错误的数组下标，后续回溯会弹错 trail 位置。
        while boundaries.length() > backtrack_level + 1 {
          boundaries.pop() |> ignore
        }
        decision_level = backtrack_level
        let new_index = clauses.length()
        clauses.push({ literals: learnt, learnt: true, })
        lbds.push(new_lbd)
        proof.learn(learnt)
        let live_learnt = clauses.length() - first_learnt
        stats = {
          ..stats,
          learnt_clauses: stats.learnt_clauses + 1,
          peak_learnt_clauses: if live_learnt > stats.peak_learnt_clauses {
            live_learnt
          } else {
            stats.peak_learnt_clauses
          },
        }
        if learnt.length() > 1 {
          add_watch(watches, negate_lit(learnt[0]), new_index)
          add_watch(watches, negate_lit(learnt[1]), new_index)
        }
        // unit 和 asserting literal 均在回溯后入 trail；unit 明确使用 level 0。
        enqueue_learnt(
          learnt, assign, levels, reasons, trail, decision_level, new_index,
        )
        if stats.conflicts >= next_restart && decision_level > 0 {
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
          while boundaries.length() > 1 {
            boundaries.pop() |> ignore
          }
          decision_level = 0
          stats = { ..stats, restarts: stats.restarts + 1, }
          restart_index += 1
          next_restart = stats.conflicts + 100 * luby(2, restart_index)
          // 学习库精简只在 restart 时触发，每 500 次冲突最多一次。
          // 根层仍被引用为原因的子句（locked）与当前新学子句受保护。
          if stats.conflicts >= next_cleanup {
            let removed = reduce_learnts(
              clauses, lbds, watches, reasons, first_learnt, new_index, proof,
            )
            stats = {
              ..stats,
              deleted_clauses: stats.deleted_clauses + removed,
            }
            next_cleanup = stats.conflicts + 500
          }
        }
        Continue
      }
      None =>
        if decision_level < assumptions.length() {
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
            if proof is Trace(steps) {
              steps.push(Final)
            }
            return (Unsat, stats, core)
          }
          // 假设已经为真时建立空决策层，保持“假设下标 = 决策层”的对应关系。
          Continue
        } else {
          // 从堆顶取活动度最高且编号最小的未赋值变量；已赋值残留项直接丢弃。
          let mut chosen = 0
          let choosing = true
          while choosing {
            match var_heap_pop(activity, order) {
              Some(v) =>
                if assign[v - 1] == -1 {
                  chosen = v
                  break
                }
              None => break
            }
          }
          if chosen == 0 {
            let model : Array[Literal] = []
            let mut i = 0
            while i < max_var {
              model.push(
                if assign[i] == 1 {
                  literal(i + 1)
                } else {
                  literal(i + 1, negated=true)
                },
              )
              i += 1
            }
            validate_model(input, model)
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
