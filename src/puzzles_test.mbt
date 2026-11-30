///|
test "sudoku variable numbering follows row col value" {
  let grid = @src.sudoku(9, Array::make(81, 0))
  grid.givens[0] = 5
  let (clauses, variables) = @src.encode_sudoku(grid)
  assert_eq(variables, 729)
  let mut found = false
  for clause in clauses {
    if clause.literals.length() == 1 && clause.literals[0].variable == 5 {
      assert_true(!clause.literals[0].negated)
      found = true
    }
  }
  assert_true(found)
}

///|
test "conflicting sudoku givens produce an empty clause" {
  let grid = @src.sudoku(9, Array::make(81, 0))
  grid.givens[0] = 5
  grid.givens[1] = 5
  let (clauses, _) = @src.encode_sudoku(grid)
  let mut empty = false
  for clause in clauses {
    if clause.literals.is_empty() {
      empty = true
    }
  }
  assert_true(empty)
}

///|
test "invalid sudoku raises and small queens are unsat" {
  @test.assert_raise(() => {
    @src.encode_sudoku(@src.sudoku(8, Array::make(81, 0)))
  })
  @test.assert_raise(() => {
    @src.encode_sudoku(@src.sudoku(9, Array::make(80, 0)))
  })
  let (clauses, variables) = @src.encode_n_queens(@src.n_queens(3))
  assert_eq(variables, 0)
  assert_eq(clauses, [@src.make_clause([])])
}

///|
test "four queens uses sixteen variables" {
  let (clauses, variables) = @src.encode_n_queens(@src.n_queens(4))
  assert_eq(variables, 16)
  assert_true(clauses.length() > 0)
}
