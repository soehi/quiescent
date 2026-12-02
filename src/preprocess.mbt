///|
/// 公开的基础预处理结果；有界 SSR/BVE 使用独立的内部入口。
///
/// 基础入口只做两类化简：
/// 1. 根层单元传播：单元子句隐含的赋值会写入 `assignments`，
///    被满足的子句删除，被证伪的文字删除；
/// 2. 纯文字消除（默认关闭）：变量在剩余公式中只以单一极性出现时，
///    按该极性赋值并删除相关子句。
///
/// 单元传播保持逻辑等价，赋值是公式的逻辑蕴含；纯文字赋值只保持可满足性，
/// 并不是逻辑蕴含，因此默认关闭，避免破坏 UNSAT 证书。
/// 基础入口的输出顺序严格跟随输入顺序。
pub struct PreprocessResult {
  /// 化简后的子句；被满足子句已删除，被固定文字已替换。
  clauses : Array[Clause]
  /// 预处理确定的赋值，按确定顺序排列，需要回填到最终 SAT 模型。
  assignments : Array[Literal]
  /// 单元传播或空子句检测发现矛盾。
  unsat : Bool
  /// 输入子句数减去输出子句数（含被满足子句、被单元传播消费的子句、
  /// 归一化阶段丢弃的重言子句）。
  removed_clauses : Int32
  /// 输入文字出现次数减去输出文字出现次数（含归一化去重、重言、
  /// 被满足子句、被证伪文字与单元子句消费）。
  removed_literals : Int32
}

///|
fn pp_negate(lit : Literal) -> Literal {
  { variable: lit.variable, negated: !lit.negated, }
}

///|
fn pp_lit_code(lit : Literal) -> Int32 {
  lit.variable * 2 + lit.negated.to_int()
}

///|
/// `assign` 以变量编号为下标：0 未赋值，1 为真，-1 为假。
fn pp_lit_value(assign : Array[Int32], lit : Literal) -> Int32 {
  let value = assign[lit.variable]
  if value == 0 {
    0
  } else if lit.negated {
    -value
  } else {
    value
  }
}

///|
priv suberror PpDeadline {
  PpDeadline(String)
}

///|
priv struct PpClock {
  deadline : Deadline
  mut ticks : Int32
}

///|
fn pp_check_deadline(clock : PpClock?) -> Unit raise {
  if clock is Some(clock) {
    clock.ticks = 0
    if deadline_reason(Some(clock.deadline)) is Some(message) {
      raise PpDeadline(message)
    }
  }
}

///|
fn pp_tick(clock : PpClock?) -> Unit raise {
  if clock is Some(clock) {
    clock.ticks += 1
    if clock.ticks == 1024 {
      pp_check_deadline(Some(clock))
    }
  }
}

///|
/// 与 `solve` 的输入归一化保持等价：拒绝 learnt 子句与非法变量编号，
/// 删除重言子句，同一子句内按首次出现顺序去重。
fn pp_normalize(input : Array[Clause]) -> (Array[Clause], Int32) raise {
  let mut max_var = 0
  let output : Array[Clause] = []
  for raw in input {
    if raw.learnt {
      raise ParseError(
        "preprocess 只接受原始子句；learnt 必须为 false",
      )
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
      if seen.contains(pp_lit_code(pp_negate(lit))) {
        tautology = true
      } else if !seen.contains(pp_lit_code(lit)) {
        seen.set(pp_lit_code(lit), true)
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
fn pp_count_literals(clauses : Array[Clause]) -> Int32 {
  let mut total = 0
  for clause in clauses {
    total += clause.literals.length()
  }
  total
}

///|
/// 根层单元传播与可选纯文字消除。
///
/// 输入必须与 `solve` 的输入契约一致：全部为原始子句（`learnt = false`），
/// 变量编号为正数，否则抛出 `ParseError`。
///
/// 单元传播返回的 `assignments` 必须回填最终模型；`unsat = true` 表示
/// 仅靠单元传播即可导出矛盾。纯文字消除默认关闭，因为其赋值不是逻辑蕴含。
pub fn preprocess(
  clauses : Array[Clause],
  allow_pure_literal~ : Bool = false,
) -> PreprocessResult raise {
  let input_literals = pp_count_literals(clauses)
  let (normalized, max_var) = pp_normalize(clauses)
  let (remaining, assignments, unsat) = pp_propagate(
    normalized, max_var, allow_pure_literal,
  )
  {
    clauses: remaining,
    assignments,
    unsat,
    removed_clauses: clauses.length() - remaining.length(),
    removed_literals: input_literals - pp_count_literals(remaining),
  }
}

///|
fn pp_propagate(
  normalized : Array[Clause],
  max_var : Int32,
  allow_pure_literal : Bool,
) -> (Array[Clause], Array[Literal], Bool) {
  // None 表示该子句已被删除；保留下标以维持输入顺序。
  let work : Array[Clause?] = []
  for clause in normalized {
    work.push(Some(clause))
  }
  let assign = Array::make(max_var + 1, 0)
  let assignments : Array[Literal] = []
  let mut unsat = false
  let mut progress = true
  while progress {
    progress = false
    // 第一遍：删除被满足子句与被证伪文字，空子句立即判定 UNSAT。
    let mut index = 0
    while index < work.length() {
      match work[index] {
        None => ()
        Some(clause) =>
          if clause.literals.is_empty() {
            unsat = true
          } else {
            let kept : Array[Literal] = []
            let mut satisfied = false
            for lit in clause.literals {
              let value = pp_lit_value(assign, lit)
              if value == 1 {
                satisfied = true
                break
              } else if value == 0 {
                kept.push(lit)
              }
            }
            if satisfied {
              work[index] = None
            } else if kept.is_empty() {
              unsat = true
            } else if kept.length() != clause.literals.length() {
              work[index] = Some({ literals: kept, learnt: false, })
              progress = true
            }
          }
      }
      if unsat {
        break
      }
      index += 1
    }
    if unsat {
      break
    }
    // 第二遍：按输入顺序取单元子句赋值；与已有赋值冲突即 UNSAT。
    let mut unit_index = 0
    while unit_index < work.length() {
      match work[unit_index] {
        None => ()
        Some(clause) =>
          if clause.literals.length() == 1 {
            let lit = clause.literals[0]
            let value = pp_lit_value(assign, lit)
            if value == -1 {
              unsat = true
            } else if value == 0 {
              assign[lit.variable] = if lit.negated { -1 } else { 1 }
              assignments.push(lit)
              progress = true
            }
          }
      }
      if unsat {
        break
      }
      unit_index += 1
    }
  }

  // 纯文字消除：只保持可满足性，默认关闭。按变量编号升序贪心选取，
  // 每轮重新统计剩余极性，保证确定性且不依赖哈希遍历。
  if !unsat && allow_pure_literal {
    let positive = Array::make(max_var + 1, false)
    let negative = Array::make(max_var + 1, false)
    let mut changed = true
    while changed {
      changed = false
      let mut reset = 0
      while reset <= max_var {
        positive[reset] = false
        negative[reset] = false
        reset += 1
      }
      for item in work {
        match item {
          None => ()
          Some(clause) =>
            for lit in clause.literals {
              if lit.negated {
                negative[lit.variable] = true
              } else {
                positive[lit.variable] = true
              }
            }
        }
      }
      let mut chosen = 0
      let mut chosen_value = true
      let mut variable = 1
      while variable <= max_var {
        if assign[variable] == 0 &&
          (positive[variable] || negative[variable]) &&
          !(positive[variable] && negative[variable]) {
          chosen = variable
          chosen_value = positive[variable]
          break
        }
        variable += 1
      }
      if chosen == 0 {
        break
      }
      assign[chosen] = if chosen_value { 1 } else { -1 }
      assignments.push({ variable: chosen, negated: !chosen_value, })
      // 纯文字满足所有包含它的剩余子句，整条删除。
      let mut clause_index = 0
      while clause_index < work.length() {
        match work[clause_index] {
          None => ()
          Some(clause) => {
            let mut contains = false
            for lit in clause.literals {
              if lit.variable == chosen {
                contains = true
                break
              }
            }
            if contains {
              work[clause_index] = None
            }
          }
        }
        clause_index += 1
      }
      changed = true
    }
  }

  let remaining : Array[Clause] = []
  if !unsat {
    for item in work {
      match item {
        Some(clause) => remaining.push(clause)
        None => ()
      }
    }
  }
  (remaining, assignments, unsat)
}

///|
priv struct PpElimination {
  default_literal : Literal
  opposite_clauses : Array[Clause]
}

///|
priv struct BoundedPreprocessResult {
  clauses : Array[Clause]
  assignments : Array[Literal]
  eliminations : Array[PpElimination]
  unsat : Bool
  max_var : Int32
  // 净减少量以归一化后的输入为基准，不计归一化本身。
  removed_clauses : Int32
  removed_literals : Int32
}

///|
// 每条子句在开放的文字只剩一个时入队一次。只访问新赋值的两个 posting
// list，避免长单位链每传播一步就遍历整条公式。保留公共基础入口的顺序。
fn pp_propagate_bounded(
  clauses : Array[Clause],
  max_var : Int32,
  clock : PpClock?,
) -> (Array[Clause], Array[Literal], Bool) raise {
  let queue : Array[Int32] = []
  let assignments : Array[Literal] = []
  for index, clause in clauses {
    pp_tick(clock)
    match clause.literals.length() {
      0 => return ([], assignments, true)
      1 => queue.push(index)
      _ => ()
    }
  }
  if queue.is_empty() {
    return (clauses, assignments, false)
  }
  let counts = Array::make(clauses.length(), 0)
  let satisfied = Array::make(clauses.length(), false)
  let assign = Array::make(max_var + 1, 0)
  let occurrences : @hashmap.HashMap[Int32, Array[Int32]] = @hashmap.HashMap([])
  for index, clause in clauses {
    pp_tick(clock)
    counts[index] = clause.literals.length()
    pp_add_occurrences(occurrences, clause, index, clock~)
  }
  let mut head = 0
  while head < queue.length() {
    pp_tick(clock)
    let index = queue[head]
    head += 1
    if satisfied[index] {
      continue
    }
    for lit in clauses[index].literals {
      pp_tick(clock)
      if assign[lit.variable] != 0 {
        continue
      }
      assignments.push(lit)
      assign[lit.variable] = if lit.negated { -1 } else { 1 }
      let key = pp_lit_code(lit)
      for true_id in occurrences.get_or_default(key, []) {
        pp_tick(clock)
        satisfied[true_id] = true
      }
      let opposite = pp_lit_code(pp_negate(lit))
      for false_id in occurrences.get_or_default(opposite, []) {
        pp_tick(clock)
        if !satisfied[false_id] {
          counts[false_id] -= 1
          match counts[false_id] {
            0 => return ([], assignments, true)
            1 => queue.push(false_id)
            _ => ()
          }
        }
      }
      break
    }
  }
  let remaining : Array[Clause] = []
  for index, clause in clauses {
    pp_tick(clock)
    if !satisfied[index] {
      if counts[index] == clause.literals.length() {
        remaining.push(clause)
      } else {
        let literals : Array[Literal] = []
        for lit in clause.literals {
          pp_tick(clock)
          if assign[lit.variable] == 0 {
            literals.push(lit)
          }
        }
        remaining.push({ literals, learnt: false, })
      }
    }
  }
  (remaining, assignments, false)
}

///|
fn pp_make_clock(deadline : Deadline?) -> PpClock? {
  deadline.map(fn(deadline) { { deadline, ticks: 0, } })
}

///|
fn pp_literal_delta(
  input : Array[Clause],
  output : Array[Clause],
  clock : PpClock?,
) -> Int32 raise {
  // 短路无变化的常见情形，避免无根层单位时多一次全表遍历。
  if input.length() == output.length() && physical_equal(input, output) {
    return 0
  }
  let mut difference = 0
  for clause in input {
    pp_tick(clock)
    difference += clause.literals.length()
  }
  for clause in output {
    pp_tick(clock)
    difference -= clause.literals.length()
  }
  difference
}

///|
/// 已归一化的 proof-safe 根层传播入口；不尝试纯文字、SSR 或 BVE。
/// 小规模根层结论优先于检查时钟，后续搜索仍使用原截止时间。
fn preprocess_normalized(
  clauses : Array[Clause],
  max_var : Int32,
  deadline~ : Deadline? = None,
) -> PreprocessResult raise {
  let clock = pp_make_clock(deadline)
  let (remaining, assignments, unsat) = pp_propagate_bounded(
    clauses, max_var, clock,
  )
  let removed_literals = pp_literal_delta(
    clauses,
    remaining,
    if unsat {
      None
    } else {
      clock
    },
  )
  {
    clauses: remaining,
    assignments,
    unsat,
    removed_clauses: clauses.length() - remaining.length(),
    removed_literals,
  }
}

///|
// 限制单次候选的成本；超长的子句仍保留在公式中。
const PP_MAX_PARENT_WIDTH = 32

///|
const PP_MAX_OCCURRENCES = 16

///|
const PP_MAX_RESOLUTION_PAIRS = 64

///|
const PP_MAX_RESOLVENT_WIDTH = 16

///|
fn pp_add_occurrences(
  occurrences : @hashmap.HashMap[Int32, Array[Int32]],
  clause : Clause,
  index : Int32,
  clock~ : PpClock? = None,
) -> Unit raise {
  for lit in clause.literals {
    pp_tick(clock)
    occurrences.get_or_init(pp_lit_code(lit), fn() { [] }).push(index)
  }
}

///|
// (p ∨ A) 与 (¬p ∨ B)，A ⊆ B 时，第二条可缩成 B。
fn pp_ssr(
  clauses : Array[Clause],
  pair_budget : Int32,
  clock : PpClock?,
) -> (Array[Clause], Bool) raise {
  if pair_budget <= 0 {
    return (clauses, false)
  }
  let occurrences : @hashmap.HashMap[Int32, Array[Int32]] = @hashmap.HashMap([])
  for index, clause in clauses {
    pp_tick(clock)
    if clause.literals.length() <= PP_MAX_PARENT_WIDTH {
      pp_add_occurrences(occurrences, clause, index)
    }
  }
  let mut remaining = pair_budget
  let mut work = clauses
  let mut changed = false
  for source_index in 0..<clauses.length() {
    pp_tick(clock)
    let source = work[source_index]
    let width = source.literals.length()
    if width == 0 || width > PP_MAX_PARENT_WIDTH {
      continue
    }
    let keys : @hashmap.HashMap[Int32, Bool] = @hashmap.HashMap([])
    for lit in source.literals {
      keys.set(pp_lit_code(lit), true)
    }
    for pivot in source.literals {
      let opposite = pp_negate(pivot)
      let candidates = occurrences.get_or_default(pp_lit_code(opposite), [])
      for index in candidates {
        pp_tick(clock)
        if remaining == 0 {
          return (work, changed)
        }
        remaining -= 1
        let target = work[index]
        if target.literals.length() < width {
          continue
        }
        let mut matched = 0
        let mut has_opposite = false
        for lit in target.literals {
          if lit == opposite {
            has_opposite = true
          } else if keys.contains(pp_lit_code(lit)) {
            matched += 1
          }
        }
        // 候选索引只读；此前的 SSR 可能已经删掉目标中的 ¬p。
        if has_opposite && matched == width - 1 {
          let kept = target.literals.filter(fn(lit) { lit != opposite })
          if !changed {
            work = clauses.copy()
            changed = true
          }
          work[index] = { literals: kept, learnt: false, }
        }
      }
    }
  }
  (work, changed)
}

///|
// 忽略已删除子句，但把访问过的索引（包括 tombstone）计入全局预算。
fn pp_live_occurrences(
  work : Array[Clause?],
  indices : Array[Int32],
  budget : @ref.Ref[Int32],
  clock : PpClock?,
) -> (Array[Int32], Int32)? raise {
  let live : Array[Int32] = []
  let mut total_width = 0
  for index in indices {
    pp_tick(clock)
    if budget.val == 0 {
      return None
    }
    budget.val -= 1
    if work[index] is Some(clause) {
      let width = clause.literals.length()
      if live.length() == PP_MAX_OCCURRENCES || width > PP_MAX_PARENT_WIDTH {
        return None
      }
      live.push(index)
      total_width += width
    }
  }
  Some((live, total_width))
}

///|
// None 表示重言 resolvent；Some([]) 则是必须保留的空子句。
fn pp_resolvent(
  left : Clause,
  right : Clause,
  variable : Int32,
) -> Array[Literal]? {
  let seen : @hashmap.HashMap[Int32, Bool] = @hashmap.HashMap([])
  let literals : Array[Literal] = []
  for side in [left, right] {
    for lit in side.literals {
      if lit.variable == variable {
        continue
      }
      if seen.contains(pp_lit_code(pp_negate(lit))) {
        return None
      }
      let key = pp_lit_code(lit)
      if !seen.contains(key) {
        seen.set(key, true)
        literals.push(lit)
      }
    }
  }
  Some(literals)
}

///|
fn pp_plan_bve(
  positive : Array[Clause],
  negative : Array[Clause],
  variable : Int32,
  removed_width : Int32,
  budget : @ref.Ref[Int32],
  clock : PpClock?,
) -> Array[Clause]? raise {
  let removed_count = positive.length() + negative.length()
  let resolvents : Array[Clause] = []
  let signatures : Array[Array[Int32]] = []
  let mut total_width = 0
  for left in positive {
    for right in negative {
      pp_tick(clock)
      if budget.val == 0 {
        return None
      }
      budget.val -= 1
      if pp_resolvent(left, right, variable) is Some(literals) {
        let width = literals.length()
        if width > PP_MAX_RESOLVENT_WIDTH {
          return None
        }
        let signature = literals.map(pp_lit_code)
        signature.sort()
        if signatures.contains(signature) {
          continue
        }
        total_width += width
        if resolvents.length() == removed_count || total_width > removed_width {
          return None
        }
        signatures.push(signature)
        resolvents.push({ literals, learnt: false, })
      }
    }
  }
  Some(resolvents)
}

///|
fn pp_bve(
  clauses : Array[Clause],
  work_budget : Int32,
  eliminations : Array[PpElimination],
  clock : PpClock?,
) -> Array[Clause] raise {
  if work_budget <= 0 || clauses.is_empty() {
    return clauses
  }
  let work : Array[Clause?] = []
  let variables : Array[Int32] = []
  let occurrences : @hashmap.HashMap[Int32, Array[Int32]] = @hashmap.HashMap([])
  for index, clause in clauses {
    pp_tick(clock)
    work.push(Some(clause))
    // 先登记极性，按变量编号升序试探；不依赖哈希迭代顺序。
    for lit in clause.literals {
      pp_tick(clock)
      let key = pp_lit_code(lit)
      if !occurrences.contains(key) &&
        !occurrences.contains(pp_lit_code(pp_negate(lit))) {
        variables.push(lit.variable)
      }
      occurrences.get_or_init(key, fn() { [] }).push(index)
    }
  }
  variables.sort()
  pp_check_deadline(clock)
  let budget = @ref.Ref(work_budget)
  // 每个变量只试探一次；失败或预算耗尽不提交部分消除。
  for variable in variables {
    pp_tick(clock)
    if budget.val == 0 {
      break
    }
    let pivot = literal(variable)
    let pos = occurrences.get_or_default(pp_lit_code(pivot), [])
    let neg = occurrences.get_or_default(pp_lit_code(pp_negate(pivot)), [])
    if pp_live_occurrences(work, pos, budget, clock)
      is Some((pos_ids, pos_width)) &&
      pp_live_occurrences(work, neg, budget, clock)
      is Some((neg_ids, neg_width)) {
      if pos_ids.length() + neg_ids.length() == 0 ||
        pos_ids.length() * neg_ids.length() > PP_MAX_RESOLUTION_PAIRS {
        continue
      }
      // 收集到的下标仍有效，且整个试探过程中不会修改 work。
      let positive = pos_ids.map(fn(index) { work[index].unwrap() })
      let negative = neg_ids.map(fn(index) { work[index].unwrap() })
      if pp_plan_bve(
          positive,
          negative,
          variable,
          pos_width + neg_width,
          budget,
          clock,
        )
        is Some(resolvents) {
        // 只需保存较少的一侧：默认满足另一侧，按需改选。
        let (default_literal, opposite_clauses) = if positive.length() <=
          negative.length() {
          (pp_negate(pivot), positive)
        } else {
          (pivot, negative)
        }
        eliminations.push({ default_literal, opposite_clauses, })
        for index in pos_ids {
          work[index] = None
        }
        for index in neg_ids {
          work[index] = None
        }
        for clause in resolvents {
          pp_add_occurrences(occurrences, clause, work.length())
          work.push(Some(clause))
        }
      }
    }
  }
  let output : Array[Clause] = []
  for item in work {
    pp_tick(clock)
    if item is Some(clause) {
      output.push(clause)
    }
  }
  output
}

///|
/// 无 proof/assumptions 的一次性求解可使用此入口。调用者须保证子句已经归一化，
/// 且 `max_var` 覆盖原公式的变量空间。关闭 BVE 后，将 `assignments` 逐条作为
/// 单位子句加回即可保持逻辑等价。此入口不生成证书。
/// `ssr_budget` 限制 SSR 候选对子句的访问次数；`bve_budget` 限制 BVE 的
/// occurrence 访问与尝试解析总数。预算非正数即跳过对应步骤。
/// 若设置 `deadline`，超时抛出 `PpDeadline`，不返回部分化简结果。
fn preprocess_bounded_normalized(
  normalized : Array[Clause],
  max_var : Int32,
  enable_bve~ : Bool = true,
  ssr_budget~ : Int32 = 20_000,
  bve_budget~ : Int32 = 20_000,
  deadline~ : Deadline? = None,
) -> BoundedPreprocessResult raise {
  let clock = pp_make_clock(deadline)
  let eliminations : Array[PpElimination] = []
  let (remaining, assignments, root_unsat) = pp_propagate_bounded(
    normalized, max_var, clock,
  )
  let (clauses, unsat) = if root_unsat {
    (remaining, true)
  } else {
    pp_check_deadline(clock)
    let (shortened, strengthened) = pp_ssr(remaining, ssr_budget, clock)
    let reduced = pp_bve(
      shortened,
      if enable_bve {
        bve_budget
      } else {
        0
      },
      eliminations,
      clock,
    )
    if strengthened || !eliminations.is_empty() {
      let (propagated, extra, unsat) = pp_propagate_bounded(
        reduced, max_var, clock,
      )
      for lit in extra {
        pp_tick(if unsat { None } else { clock })
        assignments.push(lit)
      }
      (propagated, unsat)
    } else {
      (reduced, false)
    }
  }
  let removed_literals = pp_literal_delta(
    normalized,
    clauses,
    if unsat {
      None
    } else {
      clock
    },
  )
  if !unsat {
    pp_check_deadline(clock)
  }
  {
    clauses,
    assignments,
    eliminations,
    unsat,
    max_var,
    removed_clauses: normalized.length() - clauses.length(),
    removed_literals,
  }
}

///|
/// `model` 必须是 `result.clauses` 的 SAT 模型。对未出现的自由变量默认赋假。
/// 逆序消元：如果保存的任一子句的非 pivot 文字均为假，则 pivot 必须满足
/// 该侧。若另一侧也要求相反取值，两条子句的 resolvent 就会被当前模型证伪。
fn reconstruct_preprocessed_model(
  result : BoundedPreprocessResult,
  model : Array[Literal],
) -> Array[Literal] {
  let assign = Array::make(result.max_var + 1, -1)
  for lit in model {
    if lit.variable >= 1 && lit.variable <= result.max_var {
      assign[lit.variable] = if lit.negated { -1 } else { 1 }
    }
  }
  for lit in result.assignments {
    assign[lit.variable] = if lit.negated { -1 } else { 1 }
  }
  let mut index = result.eliminations.length()
  while index > 0 {
    index -= 1
    let step = result.eliminations[index]
    let pivot = step.default_literal
    let mut value = if pivot.negated { -1 } else { 1 }
    for clause in step.opposite_clauses {
      let mut satisfied = false
      for lit in clause.literals {
        if lit.variable != pivot.variable && pp_lit_value(assign, lit) == 1 {
          satisfied = true
          break
        }
      }
      if !satisfied {
        value = -value
        break
      }
    }
    assign[pivot.variable] = value
  }
  Array::makei(result.max_var, fn(index) {
    let variable = index + 1
    literal(variable, negated=assign[variable] == -1)
  })
}
