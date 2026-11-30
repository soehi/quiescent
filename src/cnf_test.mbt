///|
/// CNF 约束编码测试。
test "variables are allocated sequentially from one" {
  let builder = @src.CnfBuilder::new()
  assert_eq(builder.new_variable(), 1)
  assert_eq(builder.new_variable(), 2)
  assert_eq(builder.new_variable(), 3)
  assert_eq(builder.num_variables, 3)
  assert_eq(builder.clauses.length(), 0)
}

///|
test "add and add_clause store non-learnt clauses" {
  let builder = @src.CnfBuilder::new()
  let x = builder.new_variable()
  let y = builder.new_variable()
  let first = [@src.literal(x)]
  builder.add(first)
  first[0] = @src.literal(y, negated=true)
  builder.add_clause([@src.literal(y), @src.literal(x, negated=true)])
  assert_eq(builder.clauses.length(), 2)
  assert_eq(builder.clauses[0].literals, [@src.literal(x)])
  assert_eq(builder.clauses[1].literals, [
    @src.literal(y),
    @src.literal(x, negated=true),
  ])
  assert_eq(builder.clauses[0].learnt, false)
  assert_eq(builder.clauses[1].learnt, false)
}

///|
test "exactly_one empty input adds an empty clause" {
  let builder = @src.CnfBuilder::new()
  builder.exactly_one([])
  assert_eq(builder.clauses.length(), 1)
  assert_eq(builder.clauses[0].literals, [])
  assert_eq(builder.clauses[0].learnt, false)
}

///|
test "exactly_one singleton adds only one clause" {
  let builder = @src.CnfBuilder::new()
  let x = builder.new_variable()
  builder.exactly_one([@src.literal(x)])
  assert_eq(builder.clauses.length(), 1)
  assert_eq(builder.clauses[0].literals, [@src.literal(x)])
}

///|
test "exactly_one three variables adds one long and three binary clauses" {
  let builder = @src.CnfBuilder::new()
  let x = builder.new_variable()
  let y = builder.new_variable()
  let z = builder.new_variable()
  builder.exactly_one([@src.literal(x), @src.literal(y), @src.literal(z)])
  assert_eq(builder.clauses.length(), 4)
  assert_eq(builder.clauses[0].literals, [
    @src.literal(x),
    @src.literal(y),
    @src.literal(z),
  ])
  assert_eq(builder.clauses[1].literals, [
    @src.literal(x, negated=true),
    @src.literal(y, negated=true),
  ])
  assert_eq(builder.clauses[2].literals, [
    @src.literal(x, negated=true),
    @src.literal(z, negated=true),
  ])
  assert_eq(builder.clauses[3].literals, [
    @src.literal(y, negated=true),
    @src.literal(z, negated=true),
  ])
}

///|
test "iff adds both implication clauses" {
  let builder = @src.CnfBuilder::new()
  let x = builder.new_variable()
  let y = builder.new_variable()
  builder.iff(@src.literal(x), @src.literal(y, negated=true))
  assert_eq(builder.clauses.length(), 2)
  assert_eq(builder.clauses[0].literals, [
    @src.literal(x, negated=true),
    @src.literal(y, negated=true),
  ])
  assert_eq(builder.clauses[1].literals, [@src.literal(y), @src.literal(x)])
}

///|
test "imply negates only the antecedent" {
  let builder = @src.CnfBuilder::new()
  let x = builder.new_variable()
  let y = builder.new_variable()
  builder.imply(@src.literal(x, negated=true), @src.literal(y))
  assert_eq(builder.clauses.length(), 1)
  assert_eq(builder.clauses[0].literals, [@src.literal(x), @src.literal(y)])
}

///|
test "at_most_one and at_least_one encode their constraints" {
  let builder = @src.CnfBuilder::new()
  let x = builder.new_variable()
  let y = builder.new_variable()
  builder.at_most_one([@src.literal(x), @src.literal(y)])
  assert_eq(builder.clauses.length(), 1)
  assert_eq(builder.clauses[0].literals, [
    @src.literal(x, negated=true),
    @src.literal(y, negated=true),
  ])
  builder.at_least_one([@src.literal(x), @src.literal(y)])
  assert_eq(builder.clauses.length(), 2)
  assert_eq(builder.clauses[1].literals, [@src.literal(x), @src.literal(y)])
}

///|
test "build returns a snapshot unaffected by later builder changes" {
  let builder = @src.CnfBuilder::new()
  let x = builder.new_variable()
  let y = builder.new_variable()
  builder.add([@src.literal(x)])
  let (clauses, num_variables) = builder.build()
  assert_eq(clauses.length(), 1)
  assert_eq(clauses[0].literals, [@src.literal(x)])
  assert_eq(num_variables, 2)

  ignore(builder.new_variable())
  builder.add([@src.literal(y)])
  builder.clauses[0].literals[0] = @src.literal(y, negated=true)
  assert_eq(clauses.length(), 1)
  assert_eq(clauses[0].literals, [@src.literal(x)])
  assert_eq(num_variables, 2)
  let (updated_clauses, updated_num_variables) = builder.build()
  assert_eq(updated_clauses.length(), 2)
  assert_eq(updated_clauses[0].literals, [@src.literal(y, negated=true)])
  assert_eq(updated_clauses[1].literals, [@src.literal(y)])
  assert_eq(updated_num_variables, 3)
}
