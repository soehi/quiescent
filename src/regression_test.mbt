///|
fn brute_sat(clauses : Array[@src.Clause], variables : Int32) -> Bool {
  for mask in 0..<(1 << variables) {
    let mut all = true
    for clause in clauses {
      let mut hit = false
      for lit in clause.literals {
        let bit = (mask >> (lit.variable - 1)) & 1
        if (bit == 1 && !lit.negated) || (bit == 0 && lit.negated) {
          hit = true
          break
        }
      }
      if !hit {
        all = false
        break
      }
    }
    if all {
      return true
    }
  }
  false
}

///|
fn check_against_brute(
  clauses : Array[@src.Clause],
  variables : Int32,
) -> Unit raise {
  let expected = brute_sat(clauses, variables)
  let (result, _, _) = @src.solve(clauses) catch {
    @src.ParseError(message) => fail("solve failed: \{message}")
    error => fail("solve failed: \{error}")
  }
  assert_true(
    match result {
      @src.Sat(_) => true
      _ => true
    },
    msg="model length mismatch",
  )
  match result {
    @src.Sat(model) => {
      assert_true(expected, msg="false SAT")
      for clause in clauses {
        let mut hit = false
        for lit in clause.literals {
          let assigned = model[lit.variable - 1].variable == lit.variable
          if assigned && !lit.negated && !model[lit.variable - 1].negated {
            hit = true
          }
          if assigned && lit.negated && model[lit.variable - 1].negated {
            hit = true
          }
        }
        assert_true(hit, msg="model does not satisfy a clause")
      }
    }
    @src.Unsat => assert_true(!expected, msg="false UNSAT")
    @src.Unknown(reason) => fail("unexpected Unknown: \{reason}")
  }
}

///|
test "root units propagate before witness model is returned" {
  let clauses = [
    @src.make_clause([@src.literal(1, negated=true)]),
    @src.make_clause([@src.literal(3)]),
    @src.make_clause([@src.literal(2, negated=true)]),
    @src.make_clause([
      @src.literal(1),
      @src.literal(2),
      @src.literal(3, negated=true),
    ]),
  ]
  let (result, _, _) = @src.solve(clauses) catch {
    @src.ParseError(message) => fail("solve failed: \{message}")
    error => fail("solve failed: \{error}")
  }
  assert_true(result is @src.Unsat)
}

///|
test "exhaustive two variable clause subsets match brute force" {
  let variants : Array[@src.Literal] = [
    @src.literal(1),
    @src.literal(1, negated=true),
    @src.literal(2),
    @src.literal(2, negated=true),
  ]
  let universe : Array[@src.Clause] = []
  for mask in 1..<(1 << variants.length()) {
    let lits : Array[@src.Literal] = []
    let mut i = 0
    while i < variants.length() {
      if ((mask >> i) & 1) == 1 {
        lits.push(variants[i])
      }
      i += 1
    }
    universe.push(@src.make_clause(lits))
  }
  for subset in 0..<(1 << universe.length()) {
    let input : Array[@src.Clause] = []
    let mut i = 0
    while i < universe.length() {
      if ((subset >> i) & 1) == 1 {
        input.push(universe[i])
      }
      i += 1
    }
    check_against_brute(input, 2)
  }
}

///|
test "deterministic random formulas match brute force" {
  let mut seed = 12345
  for _ in 0..<20_000 {
    seed = seed % 32_768 * 48_271 % 2_147_483_647
    let variables = 3 + (seed % 4).to_int()
    let count = 1 + ((seed >> 8) % 18).to_int()
    let clauses : Array[@src.Clause] = []
    let mut c = 0
    while c < count {
      seed = seed % 32_768 * 48_271 % 2_147_483_647
      let size = 1 + ((seed >> 16) % 5).to_int()
      let lits : Array[@src.Literal] = []
      let mut k = 0
      while k < size {
        seed = seed % 32_768 * 48_271 % 2_147_483_647
        let v = 1 + (seed >> 24) % variables
        lits.push(@src.literal(v, negated=((seed >> 3) & 1) == 1))
        k += 1
      }
      clauses.push(@src.make_clause(lits))
      c += 1
    }
    check_against_brute(clauses, variables) catch {
      error =>
        fail(
          "seed=\{seed} variables=\{variables} clauses=\{debug(clauses)} error=\{error}",
        )
    }
  }
}
