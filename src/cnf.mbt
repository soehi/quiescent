///|
/// CNF 约束编码器。
pub struct CnfBuilder {
  mut num_variables : Int32
  clauses : Array[Clause]
}

///|
/// 创建一个空的 CNF 约束编码器。
pub fn CnfBuilder::new() -> CnfBuilder {
  { num_variables: 0, clauses: [], }
}

///|
/// 分配一个新变量，变量编号从 1 开始。
pub fn CnfBuilder::new_variable(self : CnfBuilder) -> Int32 {
  self.num_variables += 1
  self.num_variables
}

///|
/// 添加一个子句，learnt 标记为 false。
pub fn CnfBuilder::add(self : CnfBuilder, literals : Array[Literal]) -> Unit {
  self.clauses.push({ literals: literals.copy(), learnt: false, })
}

///|
/// add 的别名。
pub fn CnfBuilder::add_clause(
  self : CnfBuilder,
  literals : Array[Literal],
) -> Unit {
  self.add(literals)
}

///|
/// 恰好一个文字为真。
pub fn CnfBuilder::exactly_one(
  self : CnfBuilder,
  literals : Array[Literal],
) -> Unit {
  self.at_least_one(literals)
  self.at_most_one(literals)
}

///|
/// 至多一个文字为真。
pub fn CnfBuilder::at_most_one(
  self : CnfBuilder,
  literals : Array[Literal],
) -> Unit {
  let len = literals.length()
  for i in 0..<len {
    for j in (i + 1)..<len {
      self.add([negate(literals[i]), negate(literals[j])])
    }
  }
}

///|
/// 至少一个文字为真。空数组会产生空子句。
pub fn CnfBuilder::at_least_one(
  self : CnfBuilder,
  literals : Array[Literal],
) -> Unit {
  self.add(literals)
}

///|
/// 添加蕴含约束 ¬a ∨ b。
pub fn CnfBuilder::imply(self : CnfBuilder, a : Literal, b : Literal) -> Unit {
  self.add([negate(a), b])
}

///|
/// 添加等价约束 (¬a ∨ b) ∧ (¬b ∨ a)。
pub fn CnfBuilder::iff(self : CnfBuilder, a : Literal, b : Literal) -> Unit {
  self.imply(a, b)
  self.imply(b, a)
}

///|
/// 返回子句数组的深拷贝与当前变量数。
pub fn CnfBuilder::build(self : CnfBuilder) -> (Array[Clause], Int32) {
  let clauses = self.clauses.map(clause => {
    literals: clause.literals.copy(),
    learnt: clause.learnt,
  })
  (clauses, self.num_variables)
}

///|
/// 取反一个文字，变量编号保持不变。
fn negate(lit : Literal) -> Literal {
  { variable: lit.variable, negated: !lit.negated, }
}
