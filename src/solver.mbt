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
    let list = watches.get_or_default(code, [])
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
/// 第一 UIP 分析。所有登记的 seen 变量，包括异常路径，均在返回前清 false。
fn analyze(
  conflict : Int32,
  clauses : Array[Clause],
  levels : Array[Int32],
  reasons : Array[Int32],
  trail : Array[Int32],
  seen : Array[Bool],
  activity : Array[Double],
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
      activity[v] += increment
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
) -> Unit {
  let lit = learnt[0]
  let v = lit.variable - 1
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
) -> Unit {
  while trail.length() > target {
    let code = trail.pop().unwrap()
    let v = code / 2 - 1
    if assign[v] == 1 {
      saved[v] = true
    } else if assign[v] == 0 {
      saved[v] = false
    }
    assign[v] = -1
    reasons[v] = -1
    levels[v] = 0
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
fn solve_internal(
  input : Array[Clause],
  budget : Int32,
  record_proof : Bool,
) -> (SolveResult, Statistics, Array[ProofStep]) raise {
  if budget < 0 {
    raise ParseError("budget 必须为非负数")
  }
  let (clauses, max_var) = normalize_clauses(input)
  let mut stats : Statistics = {
    decisions: 0,
    propagations: 0,
    conflicts: 0,
    restarts: 0,
    learnt_clauses: 0,
  }
  let proof : Array[ProofStep] = []
  for clause in clauses {
    if clause.literals.is_empty() {
      if record_proof {
        proof.push(Final)
      }
      return (Unsat, stats, proof)
    }
  }

  let assign = Array::makei(max_var, fn(_) { -1 })
  let levels = Array::makei(max_var, fn(_) { 0 })
  let reasons = Array::makei(max_var, fn(_) { -1 })
  let seen = Array::makei(max_var, fn(_) { false })
  let activity = Array::makei(max_var, fn(_) { 0.0 })
  let saved = Array::makei(max_var, fn(_) { false })
  let watches : @hashmap.HashMap[Int32, Array[Int32]] = @hashmap.HashMap([])
  let trail : Array[Int32] = []
  // 根 unit 先入 trail；根传播前长度固定，回溯不能越过它。
  let boundaries : Array[Int32] = [0]
  let qhead = @ref.Ref(0)
  let mut decision_level = 0
  let mut variable_inc = 1.0
  let mut restart_index : Int32 = 1
  let mut next_restart : Int32 = 100

  let mut clause_index = 0
  for clause in clauses {
    if clause.literals.length() == 1 {
      let lit = clause.literals[0]
      let value = if lit.negated { 0 } else { 1 }
      let old = assign[lit.variable - 1]
      if old != -1 && old != value {
        if record_proof {
          proof.push(Final)
        }
        return (Unsat, stats, proof)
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
    if record_proof {
      proof.push(Final)
    }
    return (Unsat, stats, proof)
  }
  boundaries[0] = trail.length()

  // 每个循环处理一轮传播/冲突/决策；SearchStep 使非终止循环的返回类型明确。
  let running = true
  while running {
    stats = { ..stats, propagations: stats.propagations + 1, }
    let conflict = propagate(
      watches, clauses, assign, levels, reasons, trail, qhead, decision_level,
    )
    let step : SearchStep = match conflict {
      Some(ci) => {
        stats = { ..stats, conflicts: stats.conflicts + 1, }
        if decision_level == 0 {
          if record_proof {
            proof.push(Final)
          }
          return (Unsat, stats, proof)
        }
        if stats.conflicts > budget {
          return (Unknown("冲突预算 {budget} 已耗尽"), stats, proof)
        }
        let (learnt, backtrack_level) = analyze(
          ci, clauses, levels, reasons, trail, seen, activity, variable_inc, decision_level,
        )
        variable_inc /= 0.95
        if variable_inc > 1.0e100 {
          let mut i = 0
          while i < max_var {
            activity[i] *= 1.0e-100
            i += 1
          }
          variable_inc *= 1.0e-100
        }
        cancel_until(
          boundaries[backtrack_level],
          trail,
          levels,
          reasons,
          assign,
          saved,
          qhead,
        )
        decision_level = backtrack_level
        let new_index = clauses.length()
        clauses.push({ literals: learnt, learnt: true, })
        if record_proof {
          proof.push(Add(learnt.copy()))
        }
        stats = { ..stats, learnt_clauses: stats.learnt_clauses + 1, }
        if learnt.length() > 1 {
          add_watch(watches, negate_lit(learnt[0]), new_index)
          add_watch(watches, negate_lit(learnt[1]), new_index)
        }
        // unit 和 asserting literal 均在回溯后入 trail；unit 明确使用 level 0。
        enqueue_learnt(
          learnt, assign, levels, reasons, trail, decision_level, new_index,
        )
        if decision_level == 0 {
          boundaries[0] = trail.length()
        }
        if stats.conflicts >= next_restart && decision_level > 0 {
          cancel_until(
            boundaries[0],
            trail,
            levels,
            reasons,
            assign,
            saved,
            qhead,
          )
          decision_level = 0
          stats = { ..stats, restarts: stats.restarts + 1, }
          restart_index += 1
          next_restart = stats.conflicts + 100 * luby(2, restart_index)
        }
        Continue
      }
      None => {
        let mut chosen = 0
        let mut best_activity = -1.0
        let mut v = 1
        while v <= max_var {
          if assign[v - 1] == -1 && activity[v - 1] > best_activity {
            best_activity = activity[v - 1]
            chosen = v
          }
          v += 1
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
          return (Sat(model), stats, proof)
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
        Continue
      }
    }
    match step {
      Continue => continue
    }
  }
  (Unknown("内部求解器终止"), stats, proof)
}

///|
priv enum SearchStep {
  Continue
}
