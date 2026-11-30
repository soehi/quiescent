///|
test "DIMACS parses comments multiline and multiple clauses" {
  let clauses = @src.parse_dimacs(
    "c comment\n  p cnf 3 3\n1 -2 0 3 0\n -1\n 2 0 c tail\n",
  )
  assert_eq(clauses.length(), 3)
  assert_eq(
    clauses[0],
    @src.make_clause([@src.literal(1), @src.literal(2, negated=true)]),
  )
  assert_eq(clauses[1], @src.make_clause([@src.literal(3)]))
  assert_eq(
    clauses[2],
    @src.make_clause([@src.literal(1, negated=true), @src.literal(2)]),
  )
}

///|
test "DIMACS empty clause and roundtrip" {
  let clauses = @src.parse_dimacs("p cnf 2 2\n1 -2 0\n0\n")
  assert_eq(clauses[1], @src.make_clause([]))
  let text = @src.format_dimacs(clauses, 2)
  assert_eq(@src.parse_dimacs(text), clauses)
}

///|
test "DIMACS rejects missing terminator and bad header" {
  @test.assert_raise(() => @src.parse_dimacs("p cnf 1 1\n1\n"))
  @test.assert_raise(() => @src.parse_dimacs("p cnf x 1\n1 0\n"))
  @test.assert_raise(() => @src.parse_dimacs("1 0\n"))
  @test.assert_raise(() => @src.parse_dimacs("p cnf 1 1\n-2147483649 0\n"))
}
