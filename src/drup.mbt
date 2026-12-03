///|
/// 单次求解的可选输出。旧轨迹保留原格式，DRUP 逐行写给调用方。
priv enum ProofOutput {
  NoProof
  Trace(Array[ProofStep])
  Drup((String) -> Unit raise)
}

///|
fn drup_line(literals : Array[Literal], deletion : Bool) -> String {
  let line = StringBuilder()
  if deletion {
    line.write_string("d ")
  }
  for lit in literals {
    if lit.negated {
      line.write_char('-')
    }
    line.write_string(lit.variable.to_string())
    line.write_char(' ')
  }
  line.write_string("0\n")
  line.to_string()
}

///|
fn ProofOutput::learn(
  self : ProofOutput,
  literals : Array[Literal],
) -> Unit raise {
  match self {
    NoProof => ()
    Trace(steps) => steps.push(Add(literals.copy()))
    Drup(emit) => emit(drup_line(literals, false))
  }
}

///|
fn ProofOutput::delete(
  self : ProofOutput,
  literals : Array[Literal],
) -> Unit raise {
  match self {
    Drup(emit) => emit(drup_line(literals, true))
    NoProof | Trace(_) => ()
  }
}

///|
fn ProofOutput::unsat(self : ProofOutput) -> Unit raise {
  match self {
    NoProof => ()
    Trace(steps) => steps.push(Final)
    Drup(emit) => emit("0\n")
  }
}

///|
/// 逐行输出纯文本 DRUP。仅当返回 `Unsat` 时，输出才是完整证书，
/// 最后一行为 `0\n`。SAT 和 Unknown 可留下中间步骤，且不会输出空子句。
/// 回调抛出的错误会中止求解并传给调用方。使用原始输入子句检查证书。
pub fn solve_with_drup(
  clauses : Array[Clause],
  emit~ : (String) -> Unit raise,
  budget~ : Int32 = 100_000,
  deadline~ : Deadline? = None,
  max_learnts~ : Int32 = 20_000,
  ema_alpha~ : Double = 0.0,
  hard_max_learnts~ : Int32 = 0,
  inprocessing~ : Bool = false,
) -> (SolveResult, Statistics) raise {
  if hard_max_learnts < 0 {
    raise ParseError(
      "hard_max_learnts 必须为非负数：\{hard_max_learnts}",
    )
  }
  if ema_alpha.is_nan() || ema_alpha < 0.0 || ema_alpha > 1.0 {
    raise ParseError("ema_alpha 必须在 [0, 1] 内：\{ema_alpha}")
  }
  let (result, stats, _) = solve_core(
    clauses,
    [],
    budget,
    Drup(emit),
    deadline~,
    max_learnts~,
    ema_alpha~,
    hard_max_learnts~,
    inprocessing~,
  )
  (result, stats)
}
