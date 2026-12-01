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
  /// 求解过程中同时存活的学习子句数量峰值（不含原始子句）。
  peak_learnt_clauses : Int32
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
) -> (SolveResult, Statistics, Array[ProofStep]) raise {
  let (result, stats, proof, _) = solve_internal(clauses, [], budget, deadline~)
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
) -> (SolveResult, Statistics, Array[ProofStep], Array[Literal]) raise {
  solve_internal(clauses, assumptions, budget, deadline~)
}

///|
pub fn solve_without_proof(
  clauses : Array[Clause],
  budget~ : Int32 = 100_000,
  deadline~ : Deadline? = None,
) -> (SolveResult, Statistics) raise {
  let (result, stats, _) = solve_core(clauses, [], budget, NoProof, deadline~)
  (result, stats)
}

///|
/// 以毫秒为单位设置墙钟截止时间的便捷入口。计时从本函数进入时开始，
/// 不包含调用方读取和解析输入的时间；需要覆盖解析时改用 `make_deadline`
/// 并传入各求解入口的 `deadline~`。
pub fn solve_with_deadline(
  clauses : Array[Clause],
  deadline_ms~ : Int32,
  budget~ : Int32 = 100_000,
) -> (SolveResult, Statistics) raise {
  let deadline = make_deadline(milliseconds=deadline_ms)
  let (result, stats, _) = solve_core(
    clauses,
    [],
    budget,
    NoProof,
    deadline=Some(deadline),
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
