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

///|
fn with_unit_clauses(
  clauses : Array[@src.Clause],
  literals : Array[@src.Literal],
) -> Array[@src.Clause] {
  let combined : Array[@src.Clause] = []
  for clause in clauses {
    combined.push(clause)
  }
  for lit in literals {
    combined.push(@src.make_clause([lit]))
  }
  combined
}

///|
test "deterministic random assumptions match brute force and cores are valid" {
  let mut seed = 987_654_321
  for _ in 0..<2_000 {
    seed = seed % 32_768 * 48_271 % 2_147_483_647
    let variables = 3 + (seed % 3).to_int()
    let count = 1 + ((seed >> 8) % 14).to_int()
    let clauses : Array[@src.Clause] = []
    let mut c = 0
    while c < count {
      seed = seed % 32_768 * 48_271 % 2_147_483_647
      let size = 1 + ((seed >> 16) % 4).to_int()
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
    let assumptions : Array[@src.Literal] = []
    for v in 1..<=variables {
      seed = seed % 32_768 * 48_271 % 2_147_483_647
      if ((seed >> 5) & 3) == 0 {
        assumptions.push(@src.literal(v, negated=((seed >> 7) & 1) == 1))
      }
    }
    let expected = brute_sat(with_unit_clauses(clauses, assumptions), variables)
    let (result, _, _, core) = @src.solve_with_assumptions(clauses, assumptions) catch {
      @src.ParseError(message) => fail("solve failed: \{message}")
      error => fail("solve failed: \{error}")
    }
    match result {
      @src.Sat(model) => {
        assert_true(expected, msg="false SAT under assumptions")
        for lit in assumptions {
          let got = model[lit.variable - 1]
          assert_true(
            got.variable == lit.variable && got.negated == lit.negated,
            msg="model violates an assumption",
          )
        }
        for clause in clauses {
          let mut hit = false
          for lit in clause.literals {
            let got = model[lit.variable - 1]
            if got.variable == lit.variable && got.negated == lit.negated {
              hit = true
            }
          }
          assert_true(hit, msg="model violates a clause")
        }
      }
      @src.Unsat => {
        assert_true(!expected, msg="false UNSAT under assumptions")
        for lit in core {
          let mut found = false
          for assumption in assumptions {
            if assumption == lit {
              found = true
            }
          }
          assert_true(found, msg="core contains a non-assumption literal")
        }
        assert_true(
          !brute_sat(with_unit_clauses(clauses, core), variables),
          msg="core does not reproduce UNSAT",
        )
      }
      @src.Unknown(reason) => fail("unexpected Unknown: \{reason}")
    }
  }
}

///|
/// 鸽巢原理 PHP(pigeons, holes)（pigeons = holes + 1）是经典 UNSAT 实例。
fn pigeonhole(pigeons : Int32, holes : Int32) -> Array[@src.Clause] {
  let clauses : Array[@src.Clause] = []
  for p in 0..<pigeons {
    let lits : Array[@src.Literal] = []
    for h in 0..<holes {
      lits.push(@src.literal(p * holes + h + 1))
    }
    clauses.push(@src.make_clause(lits))
  }
  for h in 0..<holes {
    for p in 0..<pigeons {
      for q in (p + 1)..<pigeons {
        clauses.push(
          @src.make_clause([
            @src.literal(p * holes + h + 1, negated=true),
            @src.literal(q * holes + h + 1, negated=true),
          ]),
        )
      }
    }
  }
  clauses
}

///|
test "learnt database deletion preserves UNSAT correctness" {
  // PHP(8,7) 在 50k 预算内会触发多次学习库精简；PHP(7,6) 在引入 LBD 重启后
  // 可能在精简阈值前结束，无法覆盖删除路径。
  let clauses = pigeonhole(8, 7)
  // 默认保留策略下 PHP(8,7) 在 4.6k 冲突内解出，存活学习库未超过 20k 软上限，
  // 不会触发删除。这里显式收紧软上限，覆盖“删除后仍保持 UNSAT”的路径。
  let (result, stats, _) = @src.solve(clauses, budget=50_000, max_learnts=2000)
  assert_true(result is @src.Unsat)
  assert_true(stats.deleted_clauses > 0)
  assert_true(stats.learnt_clauses > stats.deleted_clauses)
}
