///|
/// 确定性 WalkSAT 风格局部搜索预解。
///
/// 只作为 `solve_without_proof` 在启动 CDCL 前的有界预解：变量数或子句数超过
/// 上限时直接放弃，交给原有 CDCL 路径。算法使用固定种子的 Park–Miller 线性
/// 同余发生器、固定的翻转预算与稳定的数组遍历顺序，不依赖任何外部随机源。
/// 预解与 CDCL 共用调用方传入的 `Deadline`：入口检查一次，翻转循环每 4096 次
/// 检查一次，超时立即返回 `None` 交回 CDCL，因此不会在超时后继续占用墙钟。
/// 未设置截止时间时，同一输入重复运行会得到相同的模型、结论与统计。
///
/// 找到的赋值必须逐条通过原始输入子句校验；校验失败时返回 `None`，绝不把
/// 未验证的模型报告为 SAT。预解翻转不计入冲突预算，但受上述 deadline 约束；
/// 预算为零时不启动预解，预算与超时参数原样交给 CDCL。

///|
/// 参与局部搜索的最大变量数。超过上限的实例仍走原有 CDCL，避免给大实例
/// 引入不可控的预解开销。
const LOCAL_SEARCH_MAX_VARS : Int32 = 1024

///|
/// 参与局部搜索的最大子句数（按原始输入计）。
const LOCAL_SEARCH_MAX_CLAUSES : Int32 = 20_000

///|
/// 固定翻转预算。与冲突预算无关，保证预解的最坏工作量有界且可复现。
const LOCAL_SEARCH_MAX_FLIPS : Int32 = 2_000_000

///|
/// break 权重衰减底数（百分点）。weight(b) = floor(weight(b-1) * 40 / 100)，
/// 对应 probSAT 的 cb = 2.5。
const LOCAL_SEARCH_BREAK_DECAY : Int64 = 40L

///|
/// break 权重表长度；更大的 break 按表尾的最保守权重处理。
const LOCAL_SEARCH_BREAK_LIMIT : Int32 = 60

///|
/// 近解随机游走概率（百分比）：未满足子句不超过 2 条时，以此概率放弃加权
/// 贪心、直接随机翻转子句内一个文字，用于跨出局部极小。
const LOCAL_SEARCH_NEAR_NOISE : Int32 = 50

///|
/// 截止时间检查间隔（翻转数）。每 4096 次翻转检查一次调用方的墙钟截止，
/// 超时立即返回 None 交回 CDCL；预解因此与 CDCL 共用同一个 deadline，
/// 不会在超时后继续占用墙钟。
const LOCAL_SEARCH_DEADLINE_CHECK_FLIPS : Int32 = 4096

///|
/// 固定种子。只影响搜索轨迹，不改变结果的确定性。
const LOCAL_SEARCH_SEED : Int64 = 1_234_567_891L

///|
/// Park–Miller 最小标准线性同余发生器：state <- state * 48271 mod (2^31 - 1)。
/// 使用 Int64 中间值避免 Int32 溢出，序列完全由种子决定。
priv struct LocalRng {
  mut state : Int64
}

///|
fn LocalRng::new() -> LocalRng {
  { state: LOCAL_SEARCH_SEED, }
}

///|
fn LocalRng::next(self : LocalRng) -> Int64 {
  self.state = self.state * 48_271L % 2_147_483_647L
  self.state
}

///|
/// 返回 `[0, bound)` 内的确定性伪随机数。`bound` 必须为正。
fn LocalRng::bounded(self : LocalRng, bound : Int32) -> Int32 {
  (self.next() % bound.to_int64()).to_int()
}

///|
/// 局部搜索的可变状态。子句已去掉重复文字与恒真子句，文字编码为
/// `variable * 2 + negated`（variable 从 1 开始）。
priv struct LocalSearch {
  clauses : Array[Array[Int32]]
  occ_pos : Array[Array[Int32]]
  occ_neg : Array[Array[Int32]]
  sat_count : Array[Int32]
  unsat : Array[Int32]
  pos_in_unsat : Array[Int32]
  assign : Array[Bool]
  /// 原始单位子句固定的变量；这些变量除非所在未满足子句没有其他候选，
  /// 否则不作为翻转对象，避免局部搜索反复撞坏必然成立的单位。
  fixed_by_unit : Array[Bool]
  break_weight : Array[Int64]
  scratch : Array[Int64]
  scratch_break : Array[Int32]
  mut unsat_len : Int32
}

///|
fn LocalSearch::literal_true(self : LocalSearch, code : Int32) -> Bool {
  let variable = code / 2
  let negated = code % 2 == 1
  self.assign[variable - 1] != negated
}

///|
fn LocalSearch::add_unsat(self : LocalSearch, clause : Int32) -> Unit {
  self.pos_in_unsat[clause] = self.unsat_len
  self.unsat[self.unsat_len] = clause
  self.unsat_len = self.unsat_len + 1
}

///|
fn LocalSearch::remove_unsat(self : LocalSearch, clause : Int32) -> Unit {
  let slot = self.pos_in_unsat[clause]
  let last = self.unsat_len - 1
  let moved = self.unsat[last]
  self.unsat[slot] = moved
  self.pos_in_unsat[moved] = slot
  self.pos_in_unsat[clause] = -1
  self.unsat_len = last
}

///|
/// 调整子句的真文字计数并维护未满足子句集合。
fn LocalSearch::bump(self : LocalSearch, clause : Int32, delta : Int32) -> Unit {
  let before = self.sat_count[clause]
  let after = before + delta
  self.sat_count[clause] = after
  if before == 0 && after > 0 {
    self.remove_unsat(clause)
  } else if before > 0 && after == 0 {
    self.add_unsat(clause)
  }
}

///|
/// 翻转变量 `variable`（从 1 开始），只更新包含它的子句。
fn LocalSearch::flip(self : LocalSearch, variable : Int32) -> Unit {
  let index = variable - 1
  let old_value = self.assign[index]
  let new_value = !old_value
  self.assign[index] = new_value
  let pos_delta = if new_value { 1 } else { -1 }
  let neg_delta = -pos_delta
  for clause in self.occ_pos[index] {
    self.bump(clause, pos_delta)
  }
  for clause in self.occ_neg[index] {
    self.bump(clause, neg_delta)
  }
}

///|
/// 在未满足子句中选择一个待翻文字（probSAT 风格）。
///
/// 文字被选中的概率正比于 `cb^(-break)`：break 为该变量翻转后会使多少条当前
/// 已满足的子句变为未满足。用整数权重表近似指数衰减。未满足子句很少时以固定
/// 概率改为随机挑选，帮助跨出单子句局部极小。原始单位子句固定的变量在存在
/// 其他候选时权重置零。全程只消耗固定发生器的输出，因而完全确定。
fn LocalSearch::pick_literal(
  self : LocalSearch,
  rng : LocalRng,
  clause : Int32,
) -> Int32 {
  let literals = self.clauses[clause]
  let width = literals.length()
  if width <= 1 {
    return 0
  }
  let mut has_free = false
  let mut i = 0
  while i < width {
    if !self.fixed_by_unit[literals[i] / 2 - 1] {
      has_free = true
    }
    i = i + 1
  }
  i = 0
  while i < width {
    let code = literals[i]
    let variable = code / 2
    let opposing = if code % 2 == 0 {
      self.occ_neg[variable - 1]
    } else {
      self.occ_pos[variable - 1]
    }
    let mut score = 0
    for other in opposing {
      if self.sat_count[other] == 1 {
        score = score + 1
      }
    }
    self.scratch_break[i] = score
    i = i + 1
  }
  if self.unsat_len <= 2 && rng.bounded(100) < LOCAL_SEARCH_NEAR_NOISE {
    let mut chosen = 0
    let mut candidates = 0
    i = 0
    while i < width {
      if !has_free || !self.fixed_by_unit[literals[i] / 2 - 1] {
        candidates = candidates + 1
        if rng.bounded(candidates) == 0 {
          chosen = i
        }
      }
      i = i + 1
    }
    return chosen
  }
  let mut total : Int64 = 0L
  i = 0
  while i < width {
    let score = self.scratch_break[i]
    let capped = if score >= LOCAL_SEARCH_BREAK_LIMIT {
      LOCAL_SEARCH_BREAK_LIMIT
    } else {
      score
    }
    let blocked = has_free && self.fixed_by_unit[literals[i] / 2 - 1]
    let weight = if blocked { 0L } else { self.break_weight[capped] }
    self.scratch[i] = weight
    total = total + weight
    i = i + 1
  }
  let mut pick = rng.next() % total
  let mut chosen = width - 1
  i = 0
  while i < width {
    if pick < self.scratch[i] {
      chosen = i
      break
    }
    pick = pick - self.scratch[i]
    i = i + 1
  }
  chosen
}

///|
/// 对原始输入子句逐条校验模型。模型长度必须覆盖所有文字变量。
fn local_model_satisfies(input : Array[Clause], model : Array[Literal]) -> Bool {
  for clause in input {
    let mut satisfied = false
    for literal in clause.literals {
      if literal.variable < 1 || literal.variable > model.length() {
        return false
      }
      let value = model[literal.variable - 1]
      if value.variable == literal.variable && value.negated == literal.negated {
        satisfied = true
        break
      }
    }
    if !satisfied {
      return false
    }
  }
  true
}

///|
/// 有界预解入口。成功时返回通过原始子句校验的完整模型；任何不适合预解、
/// 输入非法（变量编号、learnt 标记）或未找到模型的情况都返回 `None`，
/// 调用方继续走原有 CDCL 路径（非法输入由 CDCL 抛出既有 `ParseError`）。
fn local_search_pre_solve(
  input : Array[Clause],
  deadline~ : Deadline? = None,
) -> Array[Literal]? {
  match deadline_reason(deadline) {
    Some(_) => return None
    None => ()
  }
  let mut max_var = 0
  for clause in input {
    if clause.learnt {
      return None
    }
    for literal in clause.literals {
      if literal.variable <= 0 {
        return None
      }
      if literal.variable > max_var {
        max_var = literal.variable
      }
    }
  }
  if max_var > LOCAL_SEARCH_MAX_VARS ||
    input.length() > LOCAL_SEARCH_MAX_CLAUSES {
    return None
  }
  // 归一化：去掉重复文字与恒真子句。空子句直接放弃预解，交给 CDCL 判 UNSAT。
  let seen_pos : Array[Bool] = Array::make(max_var + 1, false)
  let seen_neg : Array[Bool] = Array::make(max_var + 1, false)
  let normalized : Array[Array[Int32]] = Array::makei(input.length(), fn(_) {
    []
  })
  let mut clause_count = 0
  let mut max_width = 0
  for clause in input {
    let literals : Array[Int32] = []
    let mut tautology = false
    let touched : Array[Int32] = []
    for literal in clause.literals {
      let variable = literal.variable
      if literal.negated {
        if seen_pos[variable] {
          tautology = true
        }
        if !seen_neg[variable] {
          seen_neg[variable] = true
          literals.push(variable * 2 + 1)
          touched.push(variable)
        }
      } else {
        if seen_neg[variable] {
          tautology = true
        }
        if !seen_pos[variable] {
          seen_pos[variable] = true
          literals.push(variable * 2)
          touched.push(variable)
        }
      }
    }
    for variable in touched {
      seen_pos[variable] = false
      seen_neg[variable] = false
    }
    if tautology {
      continue
    }
    if literals.is_empty() {
      return None
    }
    if literals.length() > max_width {
      max_width = literals.length()
    }
    normalized[clause_count] = literals
    clause_count = clause_count + 1
  }
  let trivial_model = Array::makei(max_var, fn(i) {
    { variable: i + 1, negated: true }
  })
  if clause_count == 0 {
    // 输入只含恒真子句（或为空）：平凡赋值仍需逐条通过原始子句校验。
    if local_model_satisfies(input, trivial_model) {
      return Some(trivial_model)
    }
    return None
  }
  let fixed_by_unit : Array[Bool] = Array::make(max_var, false)
  let mut c = 0
  while c < clause_count {
    if normalized[c].length() == 1 {
      fixed_by_unit[normalized[c][0] / 2 - 1] = true
    }
    c = c + 1
  }
  let occ_pos : Array[Array[Int32]] = Array::makei(max_var, fn(_) { [] })
  let occ_neg : Array[Array[Int32]] = Array::makei(max_var, fn(_) { [] })
  c = 0
  while c < clause_count {
    for code in normalized[c] {
      let variable = code / 2
      if code % 2 == 0 {
        occ_pos[variable - 1].push(c)
      } else {
        occ_neg[variable - 1].push(c)
      }
    }
    c = c + 1
  }
  let rng = LocalRng::new()
  let assign : Array[Bool] = Array::makei(max_var, fn(_) {
    rng.bounded(2) == 1
  })
  let sat_count : Array[Int32] = Array::make(clause_count, 0)
  let unsat : Array[Int32] = Array::make(clause_count, 0)
  let pos_in_unsat : Array[Int32] = Array::make(clause_count, -1)
  let break_weight : Array[Int64] = Array::make(
    LOCAL_SEARCH_BREAK_LIMIT + 1,
    0L,
  )
  break_weight[0] = 1_000_000L
  let mut wi = 1
  while wi <= LOCAL_SEARCH_BREAK_LIMIT {
    let decayed = break_weight[wi - 1] * LOCAL_SEARCH_BREAK_DECAY / 100L
    break_weight[wi] = if decayed < 1L { 1L } else { decayed }
    wi = wi + 1
  }
  let scratch : Array[Int64] = Array::make(max_width, 1L)
  let scratch_break : Array[Int32] = Array::make(max_width, 0)
  let state : LocalSearch = {
    clauses: normalized,
    occ_pos,
    occ_neg,
    sat_count,
    unsat,
    pos_in_unsat,
    assign,
    fixed_by_unit,
    break_weight,
    scratch,
    scratch_break,
    unsat_len: 0,
  }
  c = 0
  while c < clause_count {
    let mut count = 0
    for code in normalized[c] {
      if state.literal_true(code) {
        count = count + 1
      }
    }
    state.sat_count[c] = count
    if count == 0 {
      state.add_unsat(c)
    }
    c = c + 1
  }
  let mut flips = 0
  while state.unsat_len > 0 && flips < LOCAL_SEARCH_MAX_FLIPS {
    if flips % LOCAL_SEARCH_DEADLINE_CHECK_FLIPS == 0 {
      match deadline_reason(deadline) {
        Some(_) => return None
        None => ()
      }
    }
    let clause = state.unsat[rng.bounded(state.unsat_len)]
    let literal_index = state.pick_literal(rng, clause)
    let code = normalized[clause][literal_index]
    state.flip(code / 2)
    flips = flips + 1
  }
  if state.unsat_len > 0 {
    return None
  }
  let model = Array::makei(max_var, fn(i) {
    { variable: i + 1, negated: !state.assign[i] }
  })
  if local_model_satisfies(input, model) {
    Some(model)
  } else {
    None
  }
}