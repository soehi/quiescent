///|
/// 检查一个完整模型是否满足全部子句。
///
/// `model` 中的文字按 DIMACS 语义解释（正文字表示变量为真，负文字表示为假）。
/// 模型必须为子句涉及的每个变量给出取值：未赋值变量所在的子句视为未满足。
/// 同一变量出现互相矛盾的取值时返回 `false`。变量编号必须为正。
pub fn satisfies(clauses : Array[Clause], model : Array[Literal]) -> Bool {
  let mut max_var = 0
  for lit in model {
    if lit.variable <= 0 {
      return false
    }
    if lit.variable > max_var {
      max_var = lit.variable
    }
  }
  for clause in clauses {
    for lit in clause.literals {
      if lit.variable > max_var {
        max_var = lit.variable
      }
    }
  }
  let values = Array::makei(max_var, fn(_) { -1 })
  for lit in model {
    let value = if lit.negated { 0 } else { 1 }
    let index = lit.variable - 1
    if values[index] != -1 && values[index] != value {
      return false
    }
    values[index] = value
  }
  for clause in clauses {
    let mut satisfied = false
    for lit in clause.literals {
      let value = values[lit.variable - 1]
      if (value == 1) != lit.negated {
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
