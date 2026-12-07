///|
/// 增量求解器。跨调用保留根层蕴含、watch 表、学习子句、VSIDS 活动度和相位。
/// 每轮假设和非根层决策在调用结束时撤销。原公式 UNSAT 后短路到 `reset`。
pub struct Solver {
  priv mut clauses : ClauseStore
  priv mut state : SearchState
  priv mut installed : Int32
  priv mut max_var : Int32
  priv mut cumulative : Statistics
  priv mut known_unsat : Bool
  priv max_learnts : Int32
  priv mut hard_max_learnts : Int32
  priv mut calls : Int32
  /// 确定性 EMA 活动度系数；0.0 表示使用经典 VSIDS。
  priv mut ema_alpha : Double
  /// 搜索期 proof-safe 化简开关；默认关闭，设置后对后续求解生效。
  priv mut inprocessing : Bool
}

///|
/// `max_learnts` 作为调用之间与搜索中的学习子句精简目标，负数取消限制；
/// 根层赋值的原因子句会被锁定，存活条数可能短暂超出目标。
pub fn Solver::new(max_learnts~ : Int32 = 20_000) -> Solver {
  {
    clauses: ClauseStore::new(),
    state: SearchState::new([], 0),
    installed: 0,
    max_var: 0,
    cumulative: empty_statistics(),
    known_unsat: false,
    max_learnts,
    hard_max_learnts: 0,
    calls: 0,
    ema_alpha: 0.0,
    inprocessing: false,
  }
}

///|
/// 设置搜索期 proof-safe 化简开关，默认 `false`。设置只影响后续对同一
/// `Solver` 的增量/假设求解；搜索状态持有同一标志。启用时只在决策层 0
/// 每 1000 次冲突以及每次调用回到根层后执行一遍，仅作用于学习子句区，
/// 只做重复文字去重、删除重言式、删除被根层真值满足且未被原因链引用的
/// 学习子句；不新增或缩短非重言子句，不改变默认关闭路径。
pub fn Solver::set_inprocessing(self : Solver, enable : Bool) -> Unit raise {
  self.inprocessing = enable
  self.state.inprocessing = enable
  // 后置条件：求解器与搜索状态必须持有同一标志。保留 raise 入口以匹配
  // 公开签名，正常路径不会触发。
  if self.inprocessing != self.state.inprocessing {
    raise Failure("inprocessing 标志未同步到搜索状态")
  }
}

///|
/// 设置学习库硬上限。`cap=0` 关闭硬上限（默认）；正数表示存活学习子句
/// （含锁定子句）达到该条数后，加入新学习子句前先精简，仍无法降到上限
/// 以下则本次求解返回 `Unknown` 且不加入该子句。负数抛出 `ParseError`，
/// 不改变当前设置。软目标 `max_learnts` 不受影响。
pub fn Solver::set_hard_max_learnts(self : Solver, cap : Int32) -> Unit raise {
  if cap < 0 {
    raise ParseError("hard_max_learnts 必须为非负数：\{cap}")
  }
  self.hard_max_learnts = cap
}

///|
/// 设置确定性 EMA 活动度系数。`alpha=0.0` 恢复经典 VSIDS（默认）；
/// `0 < alpha <= 1` 时变量活动度在每次冲突登记时按
/// `(1 - alpha) * activity + alpha` 更新。非法值（负数、大于 1 或 NaN）
/// 抛出 `ParseError`，不改变当前设置。
pub fn Solver::set_ema_alpha(self : Solver, alpha : Double) -> Unit raise {
  if alpha.is_nan() || alpha < 0.0 || alpha > 1.0 {
    raise ParseError("ema_alpha 必须在 [0, 1] 内：\{alpha}")
  }
  self.ema_alpha = alpha
  self.state.ema_alpha = alpha
}

///|
/// 追加一条原始子句。拒绝 `learnt` 标记与非正变量编号；重言式与重复文字
/// 留给求解时归一化处理。
pub fn Solver::add_clause(self : Solver, clause : Clause) -> Unit raise {
  if clause.learnt {
    raise ParseError(
      "add_clause 只接受原始子句；learnt 必须为 false",
    )
  }
  for lit in clause.literals {
    if lit.variable <= 0 {
      raise ParseError("变量编号必须为正整数：\{lit.variable}")
    }
  }
  self.clauses.push_literals(clause.literals, false)
}

///|
/// 以文字数组追加一条原始子句的便捷入口。
pub fn Solver::add_literals(
  self : Solver,
  literals : Array[Literal],
) -> Unit raise {
  self.add_clause(make_clause(literals))
}

///|
fn Solver::run(
  self : Solver,
  assumptions : Array[Literal],
  budget : Int32,
  deadline : Deadline?,
  trace : Array[ProofStep]?,
) -> (SolveResult, Statistics, Array[Literal]) raise {
  self.calls += 1
  if budget < 0 {
    raise ParseError("budget 必须为非负数")
  }
  let mut assumption_max = 0
  for lit in assumptions {
    if lit.variable < 1 {
      raise ParseError("假设包含非法变量编号 \{lit.variable}")
    }
    assumption_max = assumption_max.max(lit.variable)
  }
  let proof = match trace {
    Some(steps) => Trace(steps)
    None => NoProof
  }
  if self.known_unsat {
    proof.unsat()
    return (Unsat, empty_statistics(), [])
  }
  // 内核错误后的 watch 和原因链可能只完成了部分更新。
  errdefer self.clear_learnts()
  let (result, stats, core) = self.search_pending(
    assumptions, assumption_max, budget, deadline, proof,
  )
  if result is Unsat && core.is_empty() {
    self.known_unsat = true
  }
  self.cumulative = combine_statistics(self.cumulative, stats)
  (result, stats, core)
}

///|
fn Solver::search_pending(
  self : Solver,
  assumptions : Array[Literal],
  assumption_max : Int32,
  budget : Int32,
  deadline : Deadline?,
  proof : ProofOutput,
) -> (SolveResult, Statistics, Array[Literal]) raise {
  let state = self.state
  let pending : Array[Clause] = []
  let mut index = self.installed
  while index < self.clauses.count {
    pending.push(self.clauses.to_clause(index))
    index += 1
  }
  let (normalized, pending_max) = normalize_clauses(pending)
  self.max_var = self.max_var.max(pending_max)
  let model_max = self.max_var.max(assumption_max)
  state.activate(model_max)
  let initial_stats = {
    ..empty_statistics(),
    peak_learnt_clauses: state.live_learnts,
  }
  // 显式空子句与一次性入口使用相同的冲突计数口径。
  for clause in normalized {
    if clause.literals.is_empty() {
      proof.unsat()
      return (Unsat, initial_stats, [])
    }
  }
  let start = state.reserve_originals(normalized.length())
  for i, clause in normalized {
    if !state.attach_original(start + i, clause) {
      proof.unsat()
      return (Unsat, { ..initial_stats, conflicts: 1, }, [])
    }
  }
  self.installed = self.clauses.count
  let (result, stats, core) = state.search(
    ModelInput::PackedClauses(self.clauses),
    assumptions,
    budget,
    proof,
    initial_stats,
    deadline~,
    max_learnts=self.max_learnts,
    hard_max_learnts=self.hard_max_learnts,
    model_max~,
  )
  state.cancel_to_root()
  let mut removed = 0
  if self.inprocessing {
    // 回到根层后先做 proof-safe 化简；只删除学习子句，原因链已锁定保护。
    removed += state.inprocess(-1, NoProof)
  }
  if self.max_learnts >= 0 && state.live_learnts > self.max_learnts {
    // 根层赋值都是原公式的逻辑推论，清理其学习原因后仍可保留赋值。
    removed += state.reduce(-1, NoProof, self.max_learnts, between_calls=true)
  }
  (result, { ..stats, deleted_clauses: stats.deleted_clauses + removed, }, core)
}

///|
fn SearchState::attach_original(
  self : SearchState,
  index : Int32,
  clause : Clause,
) -> Bool raise {
  self.clauses.set_clause(index, clause)
  self.lbds[index] = 0
  let literals = self.clauses.literals
  let offset = self.clauses.offsets[index]
  let length = self.clauses.lengths[index]
  // 旧根层赋值已离开传播队列。新子句先挑可行 watch，再直接处理单位与矛盾。
  let mut usable = 0
  let mut i = 0
  while i < length {
    let code = literals[offset + i]
    if lit_value_code(self.assign, code) != -1 {
      let tmp = literals[offset + i]
      literals[offset + i] = literals[offset + usable]
      literals[offset + usable] = tmp
      usable += 1
      if usable == 2 {
        break
      }
    }
    i += 1
  }
  if usable == 0 {
    return false
  }
  if length > 1 {
    let retain = self.retain_mode()
    self.watches.push_code(
      literals[offset] ^ 1,
      index,
      if retain {
        literals[offset + 1]
      } else {
        literals[offset]
      },
    )
    self.watches.push_code(
      literals[offset + 1] ^ 1,
      index,
      if retain {
        literals[offset]
      } else {
        literals[offset + 1]
      },
    )
  }
  if usable == 1 && lit_value_code(self.assign, literals[offset]) == 0 {
    enqueue_code(
      literals[offset],
      self.assign,
      self.levels,
      self.reasons,
      self.trail,
      0,
      index,
    )
  }
  true
}

///|
/// 在当前公式上求解，返回本次结果、本次统计与假设核心。`assumptions` 为空时
/// 等价于普通可满足性检查；UNSAT 时第三个返回值为导致冲突的假设子集
/// （不一定最小，空集表示原公式本身不可满足）。
pub fn Solver::solve(
  self : Solver,
  assumptions~ : Array[Literal] = [],
  budget~ : Int32 = 100_000,
  deadline~ : Deadline? = None,
) -> (SolveResult, Statistics, Array[Literal]) raise {
  self.run(assumptions, budget, deadline, None)
}

///|
/// 与 `solve` 相同，并返回本次求解的教学轨迹 `ProofStep`。
pub fn Solver::solve_with_proof(
  self : Solver,
  assumptions~ : Array[Literal] = [],
  budget~ : Int32 = 100_000,
  deadline~ : Deadline? = None,
) -> (SolveResult, Statistics, Array[ProofStep], Array[Literal]) raise {
  let trace : Array[ProofStep] = []
  let (result, stats, core) = self.run(
    assumptions,
    budget,
    deadline,
    Some(trace),
  )
  (result, stats, trace, core)
}

///|
/// 已追加的原始子句数量。
pub fn Solver::clause_count(self : Solver) -> Int32 {
  self.clauses.count
}

///|
/// 当前持久学习库的条数。
pub fn Solver::learnt_clause_count(self : Solver) -> Int32 {
  self.state.live_learnts
}

///|
/// 已执行的求解次数（包括因已知 UNSAT 而短路返回的次数）。
pub fn Solver::solve_calls(self : Solver) -> Int32 {
  self.calls
}

///|
/// 所有求解的累计统计。
pub fn Solver::cumulative_statistics(self : Solver) -> Statistics {
  self.cumulative
}

///|
/// 是否已在根层判定原公式不可满足。为真时后续 `solve` 不再进入搜索。
pub fn Solver::is_known_unsat(self : Solver) -> Bool {
  self.known_unsat
}

///|
/// 丢弃学习库和关联搜索状态。保留原始子句、累计统计及已知 UNSAT 标记。
pub fn Solver::clear_learnts(self : Solver) -> Unit {
  self.state = SearchState::new(
    [],
    0,
    ema_alpha=self.ema_alpha,
    inprocessing=self.inprocessing,
  )
  self.installed = 0
  self.max_var = 0
}

///|
/// 清空公式、学习库、累计统计与已知 UNSAT 标记，恢复为新建状态。
pub fn Solver::reset(self : Solver) -> Unit {
  self.clauses = ClauseStore::new()
  self.clear_learnts()
  self.cumulative = empty_statistics()
  self.known_unsat = false
  self.calls = 0
}

///|
/// 创建增量求解器的顶层便捷入口。
pub fn new_solver(max_learnts~ : Int32 = 20_000) -> Solver {
  Solver::new(max_learnts~)
}
