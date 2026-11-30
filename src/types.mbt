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
  learnt_clauses : Int32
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
) -> (SolveResult, Statistics, Array[ProofStep]) raise {
  solve_internal(clauses, budget, true)
}

///|
pub fn solve_without_proof(
  clauses : Array[Clause],
  budget~ : Int32 = 100_000,
) -> (SolveResult, Statistics) raise {
  let (result, stats, _) = solve_internal(clauses, budget, false)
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
