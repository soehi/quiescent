///|
/// 组合谜题到 CNF 的编码。

///|
/// 标准 9×9 数独。`givens` 按行优先排列，0 表示空格。
#derive(Eq, Debug)
#warnings("-struct_never_constructed")
pub struct Sudoku {
  size : Int32
  givens : Array[Int32]
}

///|
/// 数独变量编号：x(row, col, value) = (row * 9 + col) * 9 + value。
fn sudoku_variable(row : Int32, col : Int32, value : Int32) -> Int32 {
  (row * 9 + col) * 9 + value
}

///|
/// 标准 9×9 数独 SAT 编码：每个单元恰有一个数字，每行、列、宫也恰有一个。
/// 非法尺寸、长度或数值抛出异常；冲突给定产生空子句而不是异常。
pub fn encode_sudoku(grid : Sudoku) -> (Array[Clause], Int32) raise {
  let builder = CnfBuilder::new()
  // 校验必须在创建变量之前完成，保证变量编号不依赖给定内容。
  if grid.size != 9 {
    raise ParseError("Sudoku size must be 9")
  }
  if grid.givens.length() != 81 {
    raise ParseError("Sudoku givens must contain exactly 81 values")
  }
  for value in grid.givens {
    if value < 0 || value > 9 {
      raise ParseError("Sudoku givens must be 0..9")
    }
  }

  // 按 x(row, col, value) 的编号顺序创建全部 729 个变量。
  for _ in 0..<729 {
    builder.new_variable() |> ignore
  }

  let seen = Array::makei(27, fn(_) { Array::make(10, false) })
  for row in 0..<9 {
    for col in 0..<9 {
      let box = row / 3 * 3 + col / 3
      let index = row * 9 + col
      let given = grid.givens[index]
      if given != 0 {
        for unit in [row, 9 + col, 18 + box] {
          if seen[unit][given] {
            builder.add_clause([])
          } else {
            seen[unit][given] = true
          }
        }
        builder.add_clause([literal(sudoku_variable(row, col, given))])
      }
    }
  }

  // 每个单元格恰好一个数字。
  for row in 0..<9 {
    for col in 0..<9 {
      let literals = Array::makei(9, value => {
        literal(sudoku_variable(row, col, value + 1))
      })
      builder.exactly_one(literals)
    }
  }

  // 每行恰好包含 1..9 各一次。
  for row in 0..<9 {
    for value in 1..<10 {
      builder.exactly_one(
        Array::makei(9, col => literal(sudoku_variable(row, col, value))),
      )
    }
  }

  // 每列恰好包含 1..9 各一次。
  for col in 0..<9 {
    for value in 1..<10 {
      builder.exactly_one(
        Array::makei(9, row => literal(sudoku_variable(row, col, value))),
      )
    }
  }

  // 每个 3×3 宫恰好包含 1..9 各一次。
  for box in 0..<9 {
    let box_row = box / 3 * 3
    let box_col = box % 3 * 3
    for value in 1..<10 {
      builder.exactly_one(
        Array::makei(9, offset => {
          let row = box_row + offset / 3
          let col = box_col + offset % 3
          literal(sudoku_variable(row, col, value))
        }),
      )
    }
  }

  builder.build()
}

///|
/// N 皇后谜题。
#derive(Eq, Debug)
#warnings("-struct_never_constructed")
pub struct NQueens {
  size : Int32
}

///|
/// N 皇后 SAT 编码：每行、每列恰好一个皇后，每条对角线至多一个。
/// n < 4 时返回 0 变量和仅含空子句的 UNSAT 编码。
pub fn encode_n_queens(n : NQueens) -> (Array[Clause], Int32) {
  if n.size < 4 {
    return ([{ literals: [], learnt: false, }], 0)
  }

  let builder = CnfBuilder::new()
  let mut allocated = 0
  while allocated < n.size * n.size {
    builder.new_variable() |> ignore
    allocated += 1
  }

  fn variable_at(row : Int32, col : Int32) -> Int32 {
    row * n.size + col + 1
  }

  // 每行恰好一个。
  for row in 0..<n.size {
    builder.exactly_one(
      Array::makei(n.size, col => literal(variable_at(row, col))),
    )
  }

  // 每列恰好一个。
  for col in 0..<n.size {
    builder.exactly_one(
      Array::makei(n.size, row => literal(variable_at(row, col))),
    )
  }

  // 两个方向的对角线：任意同对角线格子对至多一个皇后。
  for r1 in 0..<n.size {
    for c1 in 0..<n.size {
      for r2 in (r1 + 1)..<n.size {
        for c2 in 0..<n.size {
          if (r1 - r2).abs() == (c1 - c2).abs() {
            builder.at_most_one([
              literal(variable_at(r1, c1)),
              literal(variable_at(r2, c2)),
            ])
          }
        }
      }
    }
  }

  builder.build()
}

///|
/// 数独智能构造器，保持跨包可用。
pub fn sudoku(size : Int32, givens : Array[Int32]) -> Sudoku {
  { size, givens, }
}

///|
/// N 皇后智能构造器。
pub fn n_queens(size : Int32) -> NQueens {
  { size, }
}
