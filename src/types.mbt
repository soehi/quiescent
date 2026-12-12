///|
/// SAT 求解器公共数据类型。Int32 用于变量编号、统计和冲突预算。
#derive(Eq, Debug)
pub struct Literal {
  variable : Int32
  negated : Bool
}

///|
#derive(Eq, Debug)
pub struct Clause {
  literals : Array[Literal]
  learnt : Bool
}

///|
#derive(Eq, Debug)
pub struct Statistics {
  decisions : Int32
  propagations : Int32
  conflicts : Int32
  restarts : Int32
  /// 累计学习到的子句数量（包含随后被精简删除的子句）。
  learnt_clauses : Int32
  /// 被学习库精简删除的子句数量。
  deleted_clauses : Int32
  /// 求解过程中同时存活的学习子句数量峰值，含本次调用开始时从上一轮保留的子句。
  peak_learnt_clauses : Int32
  /// 从已归一化公式中通过预处理净移除的子句与文字出现次数。
  preprocessed_clauses : Int32
  preprocessed_literals : Int32
  /// 有界变量消去的变量数，不含仅由根层传播固定的变量。
  eliminated_variables : Int32
}

///|
#derive(Eq, Debug)
pub enum SolveResult {
  Sat(Array[Literal])
  Unsat
  Unknown(String)
}

///|
#derive(Eq, Debug)
pub enum ProofStep {
  Add(Array[Literal])
  Final
}

///|
#derive(Debug)
pub suberror ParseError {
  ParseError(String)
}

///|
pub fn literal(variable : Int32, negated~ : Bool = false) -> Literal {
  { variable, negated, }
}

///|
pub fn solve(
  clauses : Array[Clause],
  budget~ : Int32 = 100_000,
  deadline~ : Deadline? = None,
  max_learnts~ : Int32 = 20_000,
  ema_alpha~ : Double = 0.0,
  hard_max_learnts~ : Int32 = 0,
  inprocessing~ : Bool = false,
) -> (SolveResult, Statistics, Array[ProofStep]) raise {
  let (result, stats, proof, _) = solve_internal(
    clauses,
    [],
    budget,
    deadline~,
    max_learnts~,
    ema_alpha~,
    hard_max_learnts~,
    inprocessing~,
  )
  (result, stats, proof)
}

///|
/// 假设求解。`assumptions` 按给定顺序作为决策文字压入决策层；返回值的第四项
/// 是 UNSAT 时导致冲突的假设子集（不一定最小；空集表示原公式本身 UNSAT）。
/// SAT 时模型必然满足全部假设；Unknown 或 SAT 时核心为空数组。
pub fn solve_with_assumptions(
  clauses : Array[Clause],
  assumptions : Array[Literal],
  budget~ : Int32 = 100_000,
  deadline~ : Deadline? = None,
  max_learnts~ : Int32 = 20_000,
  inprocessing~ : Bool = false,
) -> (SolveResult, Statistics, Array[ProofStep], Array[Literal]) raise {
  solve_internal(
    clauses,
    assumptions,
    budget,
    deadline~,
    max_learnts~,
    inprocessing~,
  )
}

///|
pub fn solve_without_proof(
  clauses : Array[Clause],
  budget~ : Int32 = 100_000,
  deadline~ : Deadline? = None,
  max_learnts~ : Int32 = 20_000,
  bounded_preprocess~ : Bool = false,
  ema_alpha~ : Double = 0.0,
  hard_max_learnts~ : Int32 = 0,
  inprocessing~ : Bool = false,
) -> (SolveResult, Statistics) raise {
  if bounded_preprocess && budget > 0 {
    return solve_bounded(
      clauses,
      budget,
      deadline~,
      max_learnts~,
      ema_alpha~,
      hard_max_learnts~,
      inprocessing~,
    )
  }
  // 非证明路径的预解：先尝试电路型位并行预解（`circuit.mbt`），再跑有界
  // 确定性局部搜索。两者都只在预算为正时启动，以保持 `budget=0` 返回
  // Unknown 的既有语义；参数校验放在预解之前，避免 SAT 短路绕过负硬上限等
  // 错误。局部搜索使用固定种子、固定翻转预算，与 CDCL 共用同一 deadline
  // （入口及每 4096 次翻转检查，超时立即交回 CDCL）；电路预解同样在每 64 个
  // 输入一块的边界上检查 deadline。两者返回的模型都必须通过原始子句校验，
  // 否则返回 None 并落回 CDCL。预算与超时参数不做任何放宽。
  if budget > 0 {
    if hard_max_learnts < 0 {
      raise ParseError(
        "hard_max_learnts 必须为非负数：\{hard_max_learnts}",
      )
    }
    if ema_alpha.is_nan() || ema_alpha < 0.0 || ema_alpha > 1.0 {
      raise ParseError("ema_alpha 必须在 [0, 1] 内：\{ema_alpha}")
    }
    // 电路型预解先于局部搜索：完整 XOR 组 + 唯一门定义的实例在自由变量
    // 上做 64 路位并行枚举（上限 1s 且与调用方 deadline 取较小者）。结构不
    // 适用、超时或复核失败时返回 None，静默交给下面的原有路径。
    match circuit_pre_solve(clauses, deadline~) {
      Some(model) => return (Sat(model), empty_statistics())
      None => ()
    }
    match local_search_pre_solve(clauses, deadline~) {
      Some(model) => return (Sat(model), empty_statistics())
      None => ()
    }
  }
  let (result, stats, _) = solve_core(
    clauses,
    [],
    budget,
    NoProof,
    deadline~,
    max_learnts~,
    ema_alpha~,
    hard_max_learnts~,
    inprocessing~,
    xor_enabled=true,
  )
  (result, stats)
}

///|
fn empty_statistics() -> Statistics {
  {
    decisions: 0,
    propagations: 0,
    conflicts: 0,
    restarts: 0,
    learnt_clauses: 0,
    deleted_clauses: 0,
    peak_learnt_clauses: 0,
    preprocessed_clauses: 0,
    preprocessed_literals: 0,
    eliminated_variables: 0,
  }
}

///|
fn combine_statistics(left : Statistics, right : Statistics) -> Statistics {
  {
    decisions: left.decisions + right.decisions,
    propagations: left.propagations + right.propagations,
    conflicts: left.conflicts + right.conflicts,
    restarts: left.restarts + right.restarts,
    learnt_clauses: left.learnt_clauses + right.learnt_clauses,
    deleted_clauses: left.deleted_clauses + right.deleted_clauses,
    peak_learnt_clauses: if left.peak_learnt_clauses > right.peak_learnt_clauses {
      left.peak_learnt_clauses
    } else {
      right.peak_learnt_clauses
    },
    preprocessed_clauses: left.preprocessed_clauses + right.preprocessed_clauses,
    preprocessed_literals: left.preprocessed_literals +
    right.preprocessed_literals,
    eliminated_variables: left.eliminated_variables + right.eliminated_variables,
  }
}

///|
/// 收缩一组已知 UNSAT 的假设：逐项尝试删除，若删除后仍 UNSAT 则永久移除。
/// `core` 必须使 `clauses` 不可满足，本函数不重新验证这一前提。
/// 返回收缩后的子集，以及全部检查求解的累计统计；每次内部求解单独使用 `budget`，
/// `deadline` 由所有内部求解共享。Unknown 视为“不能删除”，因此结果仍保持 UNSAT。
pub fn minimize_assumptions(
  clauses : Array[Clause],
  core : Array[Literal],
  budget~ : Int32 = 100_000,
  deadline~ : Deadline? = None,
) -> (Array[Literal], Statistics) raise {
  let mut total = empty_statistics()
  let mut minimal = core
  if minimal.length() <= 1 {
    return (minimal, total)
  }
  let mut index = 0
  while index < minimal.length() {
    let candidate : Array[Literal] = []
    for i, lit in minimal {
      if i != index {
        candidate.push(lit)
      }
    }
    let (result, stats, _) = solve_core(
      clauses,
      candidate,
      budget,
      NoProof,
      deadline~,
    )
    total = combine_statistics(total, stats)
    if result is Unsat {
      minimal = candidate
    } else {
      index += 1
    }
  }
  (minimal, total)
}

///|
/// 假设求解；UNSAT 时继续收缩核心，直到删除任一假设都会变成可满足。
/// 返回的统计包含首次求解与所有收缩检查的累计值。
pub fn solve_with_minimal_core(
  clauses : Array[Clause],
  assumptions : Array[Literal],
  budget~ : Int32 = 100_000,
  deadline~ : Deadline? = None,
) -> (SolveResult, Statistics, Array[ProofStep], Array[Literal]) raise {
  let (result, stats, proof, core) = solve_internal(
    clauses,
    assumptions,
    budget,
    deadline~,
  )
  if result is Unsat {
    let (minimal, extra) = minimize_assumptions(
      clauses,
      core,
      budget~,
      deadline~,
    )
    (result, combine_statistics(stats, extra), proof, minimal)
  } else {
    (result, stats, proof, core)
  }
}

///|
/// 以毫秒为单位设置墙钟截止时间的便捷入口。计时从本函数进入时开始，
/// 不包含调用方读取和解析输入的时间；需要覆盖解析时改用 `make_deadline`
/// 并传入各求解入口的 `deadline~`。
pub fn solve_with_deadline(
  clauses : Array[Clause],
  deadline_ms~ : Int32,
  budget~ : Int32 = 100_000,
  max_learnts~ : Int32 = 20_000,
) -> (SolveResult, Statistics) raise {
  let deadline = make_deadline(milliseconds=deadline_ms)
  let (result, stats, _) = solve_core(
    clauses,
    [],
    budget,
    NoProof,
    deadline=Some(deadline),
    max_learnts~,
  )
  (result, stats)
}

///|
/// 构造普通子句，供黑盒测试与下游调用者使用。
pub fn make_clause(literals : Array[Literal]) -> Clause {
  { literals, learnt: false, }
}

///|
/// 构造带 learnt 标记的子句，用于验证求解器输入契约。
pub fn make_learnt_clause(literals : Array[Literal]) -> Clause {
  { literals, learnt: true, }
}
