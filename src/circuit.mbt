///|
/// 非证明路径的位并行电路预解。
///
/// 目标形态是“线性层 + 门层”的电路型 CNF（如 mdp 编码）：
///
/// 1. 原 CNF 中含完整 XOR 组（由 `xor.mbt` 的 `detect_xor_groups` 判定）；
/// 2. GF(2) 消元后自由变量数不超过 [`CIRCUIT_MAX_FREE_VARIABLES`]；
/// 3. 其余变量全部可以由编号更小的变量经唯一真值表确定。
///
/// 满足形态时，把自由变量按 0..2^f-1 顺序切成 64 路一组（lane），每个 lane
/// 是一次独立的完整赋值。pivot 用位掩码 XOR 求值，门用 64 位布尔运算求值，
/// 根层 unit 子句及其余无法由门定义覆盖的子句作为 lane 过滤器；命中后构造
/// 完整模型并逐条交给 `satisfies` 复核，只有复核通过才返回 SAT。
///
/// 结构不成立（无 XOR 组、自由变量过多、门定义不唯一、变量未被覆盖）或超过
/// 墙钟上限时返回 `None`，调用方静默回退到原有局部搜索/CDCL 路径。实现不含
/// 随机性：枚举顺序、消元顺序、门支撑选择都是固定的。

///|
/// 参与预解的最大变量数。
const CIRCUIT_MAX_VARIABLES : Int32 = 1024

///|
/// 参与预解的原始子句数上限。
const CIRCUIT_MAX_CLAUSES : Int32 = 20_000

///|
/// 允许枚举的自由变量数上限（2^28 个输入）。
const CIRCUIT_MAX_FREE_VARIABLES : Int32 = 28

///|
/// 门定义允许的最大支撑变量数。
const CIRCUIT_MAX_GATE_SUPPORT : Int32 = 3

///|
/// 门定义允许考察的候选其它变量数上限；超过则视为不可解码。
const CIRCUIT_MAX_GATE_CANDIDATES : Int32 = 16

///|
/// 单个 lane 处理器的位宽；自由变量 0..5 在这 64 个 lane 上并行变化。
const CIRCUIT_LANE_BITS : Int32 = 6

///|
/// 64 个 lane 全为真的掩码。
const CIRCUIT_ALL_LANES : UInt64 = 0xFFFF_FFFF_FFFF_FFFFUL

///|
/// 预解自身的墙钟上限；与调用方 deadline 取较小者。
const CIRCUIT_TIME_LIMIT_MS : Int32 = 1_000

///|
/// 两输入子计划的算子：常量。
const CIRCUIT_PLAN_CONST : Int32 = 0

///|
/// 两输入子计划的算子：`x ^ k0`。
const CIRCUIT_PLAN_COPY : Int32 = 1

///|
/// 两输入子计划的算子：`(x ^ k0) & (y ^ k1) ^ k2`。
const CIRCUIT_PLAN_AND : Int32 = 2

///|
/// 两输入子计划的算子：`(x ^ k0) | (y ^ k1) ^ k2`。
const CIRCUIT_PLAN_OR : Int32 = 3

///|
/// 两输入子计划的算子：`x ^ y ^ k0`。
const CIRCUIT_PLAN_XOR : Int32 = 4

///|
/// 两输入子计划的通用算子：`k0 ^ (x & k1) ^ (y & k2) ^ (x & y & k3)`。
const CIRCUIT_PLAN_GEN : Int32 = 5

///|
/// 三输入门与第三个变量的组合方式：直接取子计划结果。
const CIRCUIT_COMBINE_NONE : Int32 = 0

///|
/// `plan & z`。
const CIRCUIT_COMBINE_AND : Int32 = 1

///|
/// `plan | z`。
const CIRCUIT_COMBINE_OR : Int32 = 2

///|
/// `plan ^ z`。
const CIRCUIT_COMBINE_XOR : Int32 = 3

///|
/// `plan & ~z`。
const CIRCUIT_COMBINE_ANDN : Int32 = 4

///|
/// `plan | ~z`。
const CIRCUIT_COMBINE_ORN : Int32 = 5

///|
/// 通用三输入展开：`f0 ^ (z & (f1 ^ f0))`。
const CIRCUIT_COMBINE_GEN : Int32 = 6

///|
/// 一个 pivot 变量的仿射表达式。
///
/// `free_mask` 的 bit i 对应第 i 个自由变量；`lane_low` 是低 6 个自由变量在
/// 64 个 lane 上的 XOR 结果（已并入方程右值）；`block_mask` 是高自由变量位，
/// 逐块用 `popcnt(base & block_mask) & 1` 求奇偶。
priv struct CircuitPivot {
  variable : Int32
  free_mask : UInt64
  lane_low : UInt64
  block_mask : UInt64
  rhs : Int32
}

///|
/// 一个门在两变量上的可执行子计划。
priv struct CircuitPlan {
  op : Int32
  a : Int32
  b : Int32
  k0 : UInt64
  k1 : UInt64
  k2 : UInt64
  k3 : UInt64
}

///|
/// 一个门变量：先求 `plan`（必要时是 `plan1`），再与 `third` 按 `combine`
/// 组合。`inputs`/`tt` 只用于命中后的完整模型重建。
priv struct CircuitGate {
  variable : Int32
  plan : CircuitPlan
  plan1 : CircuitPlan
  combine : Int32
  third : Int32
  inputs : Array[Int32]
  tt : Int32
}

///|
/// 根层 unit 赋值。
priv struct CircuitUnit {
  variable : Int32
  value : Int32
}

///|
/// 预解所需的全部结构。
priv struct Circuit {
  max_var : Int32
  free_vars : Array[Int32]
  pivots : Array[CircuitPivot]
  gates : Array[CircuitGate]
  units : Array[CircuitUnit]
  /// lane 过滤器子句，按最大变量降序（最能区分 lane 的子句先算）。
  filter : Array[Array[Literal]]
}

///|
/// 一个变量的门定义（支撑变量升序 + 真值表）。
priv struct CircuitDefinition {
  support : Array[Int32]
  tt : Int32
}

///|
/// GF(2) 消元结果。
priv struct CircuitLinear {
  free_vars : Array[Int32]
  pivots : Array[CircuitPivot]
  free_index : Array[Int32]
  /// 变量是否为 pivot（1 号下标起）。
  is_pivot : Array[Bool]
  /// 子句是否属于被识别的完整 XOR 组。
  in_group : Array[Bool]
}

///|
/// 求 64 位整数的尾随零位数。
fn circuit_trailing_zeros(value : UInt64) -> Int32 {
  let mut word = value
  let mut count = 0
  while (word & 1UL) == 0UL {
    word = word >> 1
    count += 1
  }
  count
}

///|
/// 低 6 个自由变量在 64 个 lane 上的取值模式：bit l 为 lane l 的第 i 位。
fn circuit_lane_pattern(index : Int32) -> UInt64 {
  let mut pattern = 0UL
  let mut lane = 0
  while lane < 64 {
    if ((lane >> index) & 1) == 1 {
      pattern = pattern | (1UL << lane)
    }
    lane += 1
  }
  pattern
}

///|
/// 位集中最高的列号；空位集返回 -1。
fn circuit_highest_column(mask : Array[UInt64]) -> Int32 {
  let mut word_index = mask.length() - 1
  while word_index >= 0 {
    let word = mask[word_index]
    if word != 0UL {
      let mut bit = 63
      while ((word >> bit) & 1UL) == 0UL {
        bit -= 1
      }
      return word_index * 64 + bit
    }
    word_index -= 1
  }
  -1
}

///|
/// 位集是否包含指定列。
fn circuit_has_column(mask : Array[UInt64], column : Int32) -> Bool {
  ((mask[column / 64] >> (column % 64)) & 1UL) == 1UL
}

///|
/// GF(2) 消元：把 XOR 组化为每个 pivot 变量关于自由变量的仿射表达式。
///
/// 列按变量升序编号，pivot 取每行最高列（与 N13 原型一致），因此自由变量倾向
/// 于落在编号较小的一端，门定义可以按变量升序解码。
fn circuit_linear_solve(
  groups : Array[XorGroup],
  max_var : Int32,
  clause_count : Int32,
) -> CircuitLinear? {
  let is_support : Array[Bool] = Array::make(max_var + 1, false)
  for group in groups {
    for variable in group.variables {
      is_support[variable] = true
    }
  }
  let column_of : Array[Int32] = Array::make(max_var + 1, -1)
  let support : Array[Int32] = []
  for variable in 1..<=max_var {
    if is_support[variable] {
      column_of[variable] = support.length()
      support.push(variable)
    }
  }
  let columns = support.length()
  let words = (columns + 63) / 64
  let rows : Array[Array[UInt64]] = []
  for _ in 0..<columns {
    rows.push(Array::make(words, 0UL))
  }
  let row_rhs : Array[Int32] = Array::make(columns, 0)
  let has_pivot : Array[Bool] = Array::make(columns, false)
  for group in groups {
    let mask : Array[UInt64] = Array::make(words, 0UL)
    for variable in group.variables {
      let column = column_of[variable]
      mask[column / 64] = mask[column / 64] | (1UL << (column % 64).to_int())
    }
    let mut rhs = group.rhs
    let mut settled = false
    while !settled {
      let pivot = circuit_highest_column(mask)
      if pivot < 0 {
        if rhs == 1 {
          // 0 = 1：XOR 组互相矛盾，交回普通路径。
          return None
        }
        settled = true
      } else if has_pivot[pivot] {
        let other = rows[pivot]
        for index in 0..<words {
          mask[index] = mask[index] ^ other[index]
        }
        rhs = rhs ^ row_rhs[pivot]
      } else {
        rows[pivot] = mask
        row_rhs[pivot] = rhs
        has_pivot[pivot] = true
        settled = true
      }
    }
  }
  let pivot_columns : Array[Int32] = []
  for column in 0..<columns {
    if has_pivot[column] {
      pivot_columns.push(column)
    }
  }
  // 反向消元：把每个 pivot 列从其它行中清掉，使每行只含自由变量。
  let mut position = pivot_columns.length() - 1
  while position >= 0 {
    let column = pivot_columns[position]
    let source = rows[column]
    let source_rhs = row_rhs[column]
    for other in pivot_columns {
      if other != column && circuit_has_column(rows[other], column) {
        let target = rows[other]
        for index in 0..<words {
          target[index] = target[index] ^ source[index]
        }
        row_rhs[other] = row_rhs[other] ^ source_rhs
      }
    }
    position -= 1
  }
  let free_vars : Array[Int32] = []
  let free_index : Array[Int32] = Array::make(max_var + 1, -1)
  for column in 0..<columns {
    if !has_pivot[column] {
      free_index[support[column]] = free_vars.length()
      free_vars.push(support[column])
    }
  }
  if free_vars.length() > CIRCUIT_MAX_FREE_VARIABLES {
    return None
  }
  let is_pivot : Array[Bool] = Array::make(max_var + 1, false)
  let pivots : Array[CircuitPivot] = []
  for column in pivot_columns {
    let variable = support[column]
    is_pivot[variable] = true
    let mask = rows[column]
    let mut free_mask = 0UL
    let mut valid = true
    for word_index in 0..<words {
      let mut word = mask[word_index]
      while word != 0UL {
        let bit = circuit_trailing_zeros(word)
        word = word & (word - 1UL)
        let other = word_index * 64 + bit
        if other == column {
          continue
        }
        if other >= columns || has_pivot[other] {
          // 反向消元后仍残留 pivot 列：结构不成立。
          valid = false
          break
        }
        free_mask = free_mask | (1UL << free_index[support[other]].to_int())
      }
      if !valid {
        break
      }
    }
    if !valid {
      return None
    }
    let rhs = row_rhs[column]
    let mut lane_low = if rhs == 1 { CIRCUIT_ALL_LANES } else { 0UL }
    let mut block_mask = 0UL
    let mut free_position = 0
    while free_position < free_vars.length() {
      if ((free_mask >> free_position) & 1UL) == 1UL {
        if free_position < CIRCUIT_LANE_BITS {
          lane_low = lane_low ^ circuit_lane_pattern(free_position)
        } else {
          block_mask = block_mask | (1UL << free_position)
        }
      }
      free_position += 1
    }
    pivots.push({ variable, free_mask, lane_low, block_mask, rhs, })
  }
  let in_group : Array[Bool] = Array::make(clause_count, false)
  for group in groups {
    for index in group.clauses {
      in_group[index] = true
    }
  }
  Some({ free_vars, pivots, free_index, is_pivot, in_group, })
}

///|
/// 判断候选支撑是否覆盖一组局部子句里的全部变量。
fn circuit_covers(
  clauses : Array[Clause],
  local_clauses : Array[Int32],
  variable : Int32,
  support : Array[Int32],
) -> Bool {
  for index in local_clauses {
    for literal in clauses[index].literals {
      let other = literal.variable
      if other != variable {
        let mut found = false
        for candidate in support {
          if candidate == other {
            found = true
            break
          }
        }
        if !found {
          return false
        }
      }
    }
  }
  true
}

///|
/// 在固定支撑上穷举真值表，要求每个输入组合唯一确定门的取值。
fn circuit_truth_table(
  clauses : Array[Clause],
  local_clauses : Array[Int32],
  variable : Int32,
  support : Array[Int32],
) -> Int32? {
  let size = 1 << support.length()
  let mut table = 0
  let mut index = 0
  while index < size {
    let mut chosen = 0
    let mut count = 0
    let mut value = 0
    while value < 2 {
      let mut satisfied = true
      for clause_index in local_clauses {
        let clause = clauses[clause_index]
        let mut holds = false
        for literal in clause.literals {
          let other = literal.variable
          let literal_value = if other == variable {
            value
          } else {
            let mut selected = 0
            let mut position = 0
            while position < support.length() {
              if support[position] == other {
                selected = (index >> position) & 1
                break
              }
              position += 1
            }
            selected
          }
          if (literal_value == 1) != literal.negated {
            holds = true
            break
          }
        }
        if !holds {
          satisfied = false
          break
        }
      }
      if satisfied {
        count += 1
        chosen = value
      }
      value += 1
    }
    if count != 1 {
      return None
    }
    table = table | (chosen << index)
    index += 1
  }
  Some(table)
}

///|
/// 解码单个门变量：支撑 ≤ [`CIRCUIT_MAX_GATE_SUPPORT`]，支撑变量升序，且
/// 真值表在每个输入组合下唯一。按支撑大小 1..3 与字典序取第一个可行解。
fn circuit_decode_gate(
  clauses : Array[Clause],
  local_clauses : Array[Int32],
  variable : Int32,
) -> CircuitDefinition? {
  let seen : Array[Bool] = Array::make(variable + 1, false)
  let candidates : Array[Int32] = []
  for clause_index in local_clauses {
    for literal in clauses[clause_index].literals {
      let other = literal.variable
      if other != variable && other < variable && !seen[other] {
        seen[other] = true
        candidates.push(other)
      }
    }
  }
  candidates.sort()
  if candidates.length() > CIRCUIT_MAX_GATE_CANDIDATES {
    return None
  }
  let count = candidates.length()
  let mut size = 1
  while size <= CIRCUIT_MAX_GATE_SUPPORT {
    let mut first = 0
    while first < count {
      let mut second = first + 1
      if size == 1 {
        let support = [candidates[first]]
        if circuit_covers(clauses, local_clauses, variable, support) {
          match circuit_truth_table(clauses, local_clauses, variable, support) {
            Some(table) => return Some({ support, tt: table, })
            None => ()
          }
        }
      } else if size == 2 {
        while second < count {
          let support = [candidates[first], candidates[second]]
          if circuit_covers(clauses, local_clauses, variable, support) {
            match
              circuit_truth_table(clauses, local_clauses, variable, support) {
              Some(table) => return Some({ support, tt: table, })
              None => ()
            }
          }
          second += 1
        }
      } else {
        while second < count {
          let mut third = second + 1
          while third < count {
            let support = [
              candidates[first],
              candidates[second],
              candidates[third],
            ]
            if circuit_covers(clauses, local_clauses, variable, support) {
              match
                circuit_truth_table(clauses, local_clauses, variable, support) {
                Some(table) => return Some({ support, tt: table, })
                None => ()
              }
            }
            third += 1
          }
          second += 1
        }
      }
      first += 1
    }
    size += 1
  }
  None
}

///|
/// 由两变量真值表构造代价最低的执行计划。
fn circuit_plan_two(table : Int32, a : Int32, b : Int32) -> CircuitPlan {
  let t0 = table & 1
  let t1 = (table >> 1) & 1
  let t2 = (table >> 2) & 1
  let t3 = (table >> 3) & 1
  let none = {
    op: CIRCUIT_PLAN_CONST,
    a,
    b,
    k0: 0UL,
    k1: 0UL,
    k2: 0UL,
    k3: 0UL,
  }
  if t0 == t1 && t1 == t2 && t2 == t3 {
    return { ..none, k0: if t0 == 1 { CIRCUIT_ALL_LANES } else { 0UL }, }
  }
  if t0 == t2 && t1 == t3 {
    return if t0 == t1 {
      { ..none, k0: if t0 == 1 { CIRCUIT_ALL_LANES } else { 0UL }, }
    } else {
      {
        ..none,
        op: CIRCUIT_PLAN_COPY,
        k0: if t1 == 1 {
          0UL
        } else {
          CIRCUIT_ALL_LANES
        },
      }
    }
  }
  if t0 == t1 && t2 == t3 {
    return if t0 == t2 {
      { ..none, k0: if t0 == 1 { CIRCUIT_ALL_LANES } else { 0UL }, }
    } else {
      {
        ..none,
        op: CIRCUIT_PLAN_COPY,
        a: b,
        k0: if t2 == 1 {
          0UL
        } else {
          CIRCUIT_ALL_LANES
        },
      }
    }
  }
  if t0 == 0 && t1 == 1 && t2 == 1 && t3 == 0 {
    return { ..none, op: CIRCUIT_PLAN_XOR, }
  }
  if t0 == 1 && t1 == 0 && t2 == 0 && t3 == 1 {
    return { ..none, op: CIRCUIT_PLAN_XOR, k0: CIRCUIT_ALL_LANES, }
  }
  if t0 == 0 && t1 == 0 && t2 == 0 && t3 == 1 {
    return { ..none, op: CIRCUIT_PLAN_AND, }
  }
  if t0 == 0 && t1 == 1 && t2 == 1 && t3 == 1 {
    return { ..none, op: CIRCUIT_PLAN_OR, }
  }
  if t0 == 1 && t1 == 1 && t2 == 1 && t3 == 0 {
    return { ..none, op: CIRCUIT_PLAN_AND, k2: CIRCUIT_ALL_LANES, }
  }
  if t0 == 1 && t1 == 0 && t2 == 0 && t3 == 0 {
    return { ..none, op: CIRCUIT_PLAN_OR, k2: CIRCUIT_ALL_LANES, }
  }
  if t0 == 1 && t1 == 0 && t2 == 1 && t3 == 1 {
    return { ..none, op: CIRCUIT_PLAN_OR, k0: CIRCUIT_ALL_LANES, }
  }
  if t0 == 0 && t1 == 1 && t2 == 0 && t3 == 0 {
    return { ..none, op: CIRCUIT_PLAN_AND, k1: CIRCUIT_ALL_LANES, }
  }
  {
    ..none,
    op: CIRCUIT_PLAN_GEN,
    k0: if t0 == 1 {
      CIRCUIT_ALL_LANES
    } else {
      0UL
    },
    k1: if (t0 ^ t1) == 1 {
      CIRCUIT_ALL_LANES
    } else {
      0UL
    },
    k2: if (t0 ^ t2) == 1 {
      CIRCUIT_ALL_LANES
    } else {
      0UL
    },
    k3: if (t0 ^ t1 ^ t2 ^ t3) == 1 {
      CIRCUIT_ALL_LANES
    } else {
      0UL
    },
  }
}

///|
/// 两变量计划的求值代价（用于在三输入分解中挑选最省的形式）。
fn circuit_plan_cost(plan : CircuitPlan) -> Int32 {
  match plan.op {
    CIRCUIT_PLAN_CONST => 0
    CIRCUIT_PLAN_COPY => 1
    CIRCUIT_PLAN_XOR => 1
    CIRCUIT_PLAN_AND | CIRCUIT_PLAN_OR => 1
    _ => 4
  }
}

///|
/// 三变量函数在某一个输入排列下的最优计划；`order` 给出 (x, y, z) 在支撑中
/// 的位置。返回 (代价, 子计划, 组合方式, 子计划 1)。
fn circuit_plan_three_order(
  table : Int32,
  order : Array[Int32],
  inputs : Array[Int32],
) -> (Int32, CircuitPlan, Int32, CircuitPlan) {
  // 以 z = order[2] 做 Shannon 分解。
  let x = inputs[order[0]]
  let y = inputs[order[1]]
  let mut low_table = 0
  let mut high_table = 0
  let mut index = 0
  while index < 4 {
    let x_bit = index & 1
    let y_bit = (index >> 1) & 1
    let low_index = x_bit | (y_bit << 1)
    let high_index = low_index | 4
    if ((table >> low_index) & 1) == 1 {
      low_table = low_table | (1 << index)
    }
    if ((table >> high_index) & 1) == 1 {
      high_table = high_table | (1 << index)
    }
    index += 1
  }
  let empty_plan : CircuitPlan = {
    op: CIRCUIT_PLAN_CONST,
    a: 0,
    b: 0,
    k0: 0UL,
    k1: 0UL,
    k2: 0UL,
    k3: 0UL,
  }
  if low_table == 0 {
    let plan = circuit_plan_two(high_table, x, y)
    return (circuit_plan_cost(plan) + 1, plan, CIRCUIT_COMBINE_AND, empty_plan)
  }
  if high_table == 0 {
    let plan = circuit_plan_two(low_table, x, y)
    return (circuit_plan_cost(plan) + 1, plan, CIRCUIT_COMBINE_ANDN, empty_plan)
  }
  if low_table == 0xF {
    let plan = circuit_plan_two(high_table, x, y)
    return (circuit_plan_cost(plan) + 1, plan, CIRCUIT_COMBINE_ORN, empty_plan)
  }
  if high_table == 0xF {
    let plan = circuit_plan_two(low_table, x, y)
    return (circuit_plan_cost(plan) + 1, plan, CIRCUIT_COMBINE_OR, empty_plan)
  }
  if low_table == high_table {
    let plan = circuit_plan_two(low_table, x, y)
    return (circuit_plan_cost(plan) + 1, plan, CIRCUIT_COMBINE_XOR, empty_plan)
  }
  let low = circuit_plan_two(low_table, x, y)
  let high = circuit_plan_two(high_table, x, y)
  (
    circuit_plan_cost(low) + circuit_plan_cost(high) + 3,
    low,
    CIRCUIT_COMBINE_GEN,
    high,
  )
}

///|
/// 构造一个门变量的执行计划。三输入门在 6 个输入排列上取代价最低者，
/// 代价相同时取字典序最小的排列，保证确定性。
fn circuit_plan_gate(
  variable : Int32,
  definition : CircuitDefinition,
) -> CircuitGate {
  let inputs = definition.support
  let table = definition.tt
  let empty_plan : CircuitPlan = {
    op: CIRCUIT_PLAN_CONST,
    a: 0,
    b: 0,
    k0: 0UL,
    k1: 0UL,
    k2: 0UL,
    k3: 0UL,
  }
  if inputs.length() == 1 {
    let pair = table & 3
    return {
      variable,
      plan: circuit_plan_two(pair | (pair << 2), inputs[0], inputs[0]),
      plan1: empty_plan,
      combine: CIRCUIT_COMBINE_NONE,
      third: 0,
      inputs,
      tt: table,
    }
  }
  if inputs.length() == 2 {
    return {
      variable,
      plan: circuit_plan_two(table, inputs[0], inputs[1]),
      plan1: empty_plan,
      combine: CIRCUIT_COMBINE_NONE,
      third: 0,
      inputs,
      tt: table,
    }
  }
  let orders : Array[Array[Int32]] = [
    [0, 1, 2],
    [0, 2, 1],
    [1, 0, 2],
    [1, 2, 0],
    [2, 0, 1],
    [2, 1, 0],
  ]
  let mut best_cost = -1
  let mut best_plan = empty_plan
  let mut best_plan1 = empty_plan
  let mut best_combine = CIRCUIT_COMBINE_NONE
  let mut best_third = 0
  for order in orders {
    let (cost, plan, combine, plan1) = circuit_plan_three_order(
      table, order, inputs,
    )
    if best_cost < 0 || cost < best_cost {
      best_cost = cost
      best_plan = plan
      best_plan1 = plan1
      best_combine = combine
      best_third = inputs[order[2]]
    }
  }
  {
    variable,
    plan: best_plan,
    plan1: best_plan1,
    combine: best_combine,
    third: best_third,
    inputs,
    tt: table,
  }
}

///|
/// 在 64 个 lane 上求值一个两变量计划。
fn circuit_eval_plan(plan : CircuitPlan, values : Array[UInt64]) -> UInt64 {
  match plan.op {
    CIRCUIT_PLAN_CONST => plan.k0
    CIRCUIT_PLAN_COPY => values.unsafe_get(plan.a) ^ plan.k0
    CIRCUIT_PLAN_AND =>
      (
        (values.unsafe_get(plan.a) ^ plan.k0) &
        (values.unsafe_get(plan.b) ^ plan.k1)
      ) ^
      plan.k2
    CIRCUIT_PLAN_OR =>
      (
        (values.unsafe_get(plan.a) ^ plan.k0) |
        (values.unsafe_get(plan.b) ^ plan.k1)
      ) ^
      plan.k2
    CIRCUIT_PLAN_XOR =>
      values.unsafe_get(plan.a) ^ values.unsafe_get(plan.b) ^ plan.k0
    _ => {
      let x = values.unsafe_get(plan.a)
      let y = values.unsafe_get(plan.b)
      plan.k0 ^ (x & plan.k1) ^ (y & plan.k2) ^ (x & y & plan.k3)
    }
  }
}

///|
/// 在 64 个 lane 上求值一个门。
fn circuit_eval_gate(gate : CircuitGate, values : Array[UInt64]) -> UInt64 {
  let head = circuit_eval_plan(gate.plan, values)
  if gate.combine == CIRCUIT_COMBINE_GEN {
    let tail = circuit_eval_plan(gate.plan1, values)
    let third = values.unsafe_get(gate.third)
    return head ^ (third & (tail ^ head))
  }
  match gate.combine {
    CIRCUIT_COMBINE_NONE => head
    CIRCUIT_COMBINE_AND => head & values.unsafe_get(gate.third)
    CIRCUIT_COMBINE_OR => head | values.unsafe_get(gate.third)
    CIRCUIT_COMBINE_XOR => head ^ values.unsafe_get(gate.third)
    CIRCUIT_COMBINE_ANDN => head & values.unsafe_get(gate.third).lnot()
    _ => head | values.unsafe_get(gate.third).lnot()
  }
}

///|
/// 构造电路结构；任何不满足形态的情况返回 `None`。
fn circuit_prepare(input : Array[Clause], max_var : Int32) -> Circuit? {
  let store = ClauseStore::from_clauses(input)
  let groups = detect_xor_groups(store, max_var)
  if groups.length() == 0 {
    return None
  }
  let linear = match circuit_linear_solve(groups, max_var, input.length()) {
    Some(value) => value
    None => return None
  }
  let local_lists : Array[Array[Int32]] = []
  for _ in 0..<=max_var {
    local_lists.push([])
  }
  let unit_values : Array[Int32] = Array::make(max_var + 1, -1)
  for clause_index in 0..<input.length() {
    let literals = input[clause_index].literals
    if literals.length() == 0 {
      return None
    }
    let mut highest = 0
    for literal in literals {
      let variable = literal.variable
      if variable > highest {
        highest = variable
      }
    }
    local_lists[highest].push(clause_index)
    if literals.length() == 1 {
      let literal = literals[0]
      let value = if literal.negated { 0 } else { 1 }
      if unit_values[highest] >= 0 && unit_values[highest] != value {
        return None
      }
      unit_values[highest] = value
    }
  }
  let covered : Array[Bool] = Array::make(max_var + 1, false)
  for variable in 1..<=max_var {
    if linear.is_pivot[variable] || linear.free_index[variable] >= 0 {
      covered[variable] = true
    }
  }
  let units : Array[CircuitUnit] = []
  for variable in 1..<=max_var {
    if unit_values[variable] >= 0 {
      covered[variable] = true
      units.push({ variable, value: unit_values[variable], })
    }
  }
  let gates : Array[CircuitGate] = []
  let is_gate : Array[Bool] = Array::make(max_var + 1, false)
  for variable in 1..<=max_var {
    if covered[variable] {
      continue
    }
    let local_clauses = local_lists[variable]
    if local_clauses.length() == 0 {
      return None
    }
    match circuit_decode_gate(input, local_clauses, variable) {
      Some(definition) => {
        gates.push(circuit_plan_gate(variable, definition))
        covered[variable] = true
        is_gate[variable] = true
      }
      None => return None
    }
  }
  for variable in 1..<=max_var {
    if !covered[variable] {
      return None
    }
  }
  // lane 过滤器：既不属于 XOR 组、最大变量也不是门变量的子句。这些子句
  // 无法由构造自动满足，必须在枚举中逐 lane 检查。
  let filter_entries : Array[(Int32, Int32)] = []
  for clause_index in 0..<input.length() {
    if linear.in_group[clause_index] {
      continue
    }
    let mut highest = 0
    for literal in input[clause_index].literals {
      if literal.variable > highest {
        highest = literal.variable
      }
    }
    if is_gate[highest] {
      continue
    }
    filter_entries.push((highest, clause_index))
  }
  filter_entries.sort_by(fn(left, right) {
    if left.0 != right.0 {
      return right.0 - left.0
    }
    left.1 - right.1
  })
  let filter : Array[Array[Literal]] = []
  for entry in filter_entries {
    filter.push(input[entry.1].literals.copy())
  }
  Some({
    max_var,
    free_vars: linear.free_vars,
    pivots: linear.pivots,
    gates,
    units,
    filter,
  })
}

///|
/// 由输入编号构造完整模型（自由变量 → pivot → 门 → unit）。
fn circuit_model(circuit : Circuit, value : UInt64) -> Array[Literal] {
  let max_var = circuit.max_var
  let assign : Array[Int32] = Array::make(max_var + 1, -1)
  // 先落 unit 赋值：unit 变量可能是后续 pivot/门的输入；pivot 与门随后覆盖
  // 自己的变量，与枚举阶段的求值顺序保持一致。
  for unit in circuit.units {
    assign[unit.variable] = unit.value
  }
  let mut index = 0
  while index < circuit.free_vars.length() {
    assign[circuit.free_vars[index]] = ((value >> index) & 1UL).to_int()
    index += 1
  }
  for pivot in circuit.pivots {
    let parity = ((value & pivot.free_mask).popcnt() & 1).to_int()
    assign[pivot.variable] = parity ^ pivot.rhs
  }
  for gate in circuit.gates {
    let mut row = 0
    let mut position = 0
    while position < gate.inputs.length() {
      row = row | (assign[gate.inputs[position]] << position)
      position += 1
    }
    assign[gate.variable] = (gate.tt >> row) & 1
  }
  let model : Array[Literal] = []
  for variable in 1..<=max_var {
    let selected = assign[variable]
    model.push({
      variable,
      negated: if selected < 0 {
        false
      } else {
        selected == 0
      },
    })
  }
  model
}

///|
/// 位并行枚举自由变量；命中并通过 `satisfies` 复核时返回模型。
fn circuit_enumerate(
  circuit : Circuit,
  input : Array[Clause],
  start : @bench.Timestamp,
  limit_us : Double,
) -> Array[Literal]? {
  let max_var = circuit.max_var
  let free_count = circuit.free_vars.length()
  let lane_patterns : Array[UInt64] = []
  for index in 0..<free_count {
    lane_patterns.push(
      if index < CIRCUIT_LANE_BITS {
        circuit_lane_pattern(index)
      } else {
        0UL
      },
    )
  }
  let values : Array[UInt64] = Array::make(max_var + 1, 0UL)
  for unit in circuit.units {
    values.unsafe_set(
      unit.variable,
      if unit.value == 1 {
        CIRCUIT_ALL_LANES
      } else {
        0UL
      },
    )
  }
  let total = 1UL << free_count.to_int()
  let mut base = 0UL
  while base < total {
    if @bench.monotonic_clock_end(start) >= limit_us {
      return None
    }
    let mut index = 0
    while index < free_count {
      let lane_value = if index < CIRCUIT_LANE_BITS {
        lane_patterns.unsafe_get(index)
      } else if ((base >> index) & 1UL) == 1UL {
        CIRCUIT_ALL_LANES
      } else {
        0UL
      }
      values.unsafe_set(circuit.free_vars.unsafe_get(index), lane_value)
      index += 1
    }
    for pivot in circuit.pivots {
      let parity = (base & pivot.block_mask).popcnt() & 1
      values.unsafe_set(
        pivot.variable,
        pivot.lane_low ^ (0UL - parity.to_uint64()),
      )
    }
    for gate in circuit.gates {
      values.unsafe_set(gate.variable, circuit_eval_gate(gate, values))
    }
    let mut candidate = CIRCUIT_ALL_LANES
    for clause in circuit.filter {
      let mut mask = 0UL
      for literal in clause {
        let literal_mask = values.unsafe_get(literal.variable)
        mask = mask |
          (if literal.negated { literal_mask.lnot() } else { literal_mask })
      }
      candidate = candidate & mask
      if candidate == 0UL {
        break
      }
    }
    let mut lanes = candidate
    while lanes != 0UL {
      let lane = circuit_trailing_zeros(lanes)
      lanes = lanes & (lanes - 1UL)
      let model = circuit_model(circuit, base + lane.to_uint64())
      if satisfies(input, model) {
        return Some(model)
      }
    }
    base = base + 64UL
  }
  None
}

///|
/// 电路型预解入口。不适用的实例、结构校验失败或超时一律返回 `None`，调用方
/// 静默回退；只有通过原始子句逐条复核的模型才会返回。
fn circuit_pre_solve(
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
    if clause.literals.length() == 0 {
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
  if max_var > CIRCUIT_MAX_VARIABLES || input.length() > CIRCUIT_MAX_CLAUSES {
    return None
  }
  let start = @bench.monotonic_clock_start()
  let mut limit_us = CIRCUIT_TIME_LIMIT_MS.to_double() * 1000.0
  match deadline {
    Some(caller) => {
      let remaining = caller.limit_us - @bench.monotonic_clock_end(caller.start)
      if remaining < limit_us {
        limit_us = remaining
      }
    }
    None => ()
  }
  if limit_us <= 0.0 {
    return None
  }
  let circuit = match circuit_prepare(input, max_var) {
    Some(value) => value
    None => return None
  }
  circuit_enumerate(circuit, input, start, limit_us)
}
