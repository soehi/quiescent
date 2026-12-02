///|
let budget : Int32 = 100_000

///|
let max_learnts : Int32 = 20_000

///|
let repetitions : Int32 = 7

///|
let pigeons : Int32 = 7

///|
let holes : Int32 = 6

///|
priv struct Step {
  additions : Array[@src.Clause]
  assumptions : Array[@src.Literal]
  expect_sat : Bool
}

///|
priv struct Round {
  result : @src.SolveResult
  stats : @src.Statistics
  core : Array[@src.Literal]?
  retained : Int32?
}

///|
priv struct Sample {
  rounds : Array[Round]
  wall_us : Int64
}

///|
fn position(
  pigeon : Int32,
  hole : Int32,
  negated~ : Bool = false,
) -> @src.Literal {
  @src.literal(2 + pigeon * holes + hole, negated~)
}

///|
fn workload() -> Array[Step] {
  let gate = @src.literal(1)
  let off = @src.literal(1, negated=true)
  let marker = 2 + pigeons * holes
  let positive_marker = @src.literal(marker)
  let negative_marker = @src.literal(marker, negated=true)
  let base : Array[@src.Clause] = []
  for pigeon in 0..<pigeons {
    let lits = [off]
    for hole in 0..<holes {
      lits.push(position(pigeon, hole))
    }
    base.push(@src.make_clause(lits))
  }
  for hole in 0..<holes {
    for left in 0..<pigeons {
      for right in (left + 1)..<pigeons {
        base.push(
          @src.make_clause([
            off,
            position(left, hole, negated=true),
            position(right, hole, negated=true),
          ]),
        )
      }
    }
  }
  [
    {
      additions: base,
      assumptions: [positive_marker, gate],
      expect_sat: false,
    },
    {
      additions: [@src.make_clause([gate, position(0, 0)])],
      assumptions: [off, negative_marker],
      expect_sat: true,
    },
    {
      additions: [@src.make_clause([gate, position(0, 1, negated=true)])],
      assumptions: [negative_marker, gate],
      expect_sat: false,
    },
    {
      additions: [@src.make_clause([gate, position(1, 1)])],
      assumptions: [off, positive_marker],
      expect_sat: true,
    },
    {
      additions: [@src.make_clause([gate, position(1, 0, negated=true)])],
      assumptions: [gate, positive_marker],
      expect_sat: false,
    },
    {
      additions: [@src.make_clause([gate])],
      assumptions: [],
      expect_sat: false,
    },
  ]
}

///|
fn with_units(
  clauses : Array[@src.Clause],
  assumptions : Array[@src.Literal],
) -> Array[@src.Clause] {
  let query = clauses.copy()
  for lit in assumptions {
    query.push(@src.make_clause([lit]))
  }
  query
}

///|
fn run_incremental(steps : Array[Step]) -> Sample raise {
  let start = @bench.monotonic_clock_start()
  let solver = @src.Solver::new(max_learnts~)
  let rounds : Array[Round] = []
  for step in steps {
    for clause in step.additions {
      solver.add_clause(clause)
    }
    let (result, stats, core) = solver.solve(
      assumptions=step.assumptions,
      budget~,
    )
    rounds.push({
      result,
      stats,
      core: Some(core),
      retained: Some(solver.learnt_clause_count()),
    })
  }
  { rounds, wall_us: @bench.monotonic_clock_end(start).to_int64(), }
}

///|
fn run_fresh(steps : Array[Step]) -> Sample raise {
  let start = @bench.monotonic_clock_start()
  let clauses : Array[@src.Clause] = []
  let rounds : Array[Round] = []
  for step in steps {
    for clause in step.additions {
      clauses.push(clause)
    }
    let (result, stats) = @src.solve_without_proof(
      with_units(clauses, step.assumptions),
      budget~,
      max_learnts~,
    )
    rounds.push({ result, stats, core: None, retained: None, })
  }
  { rounds, wall_us: @bench.monotonic_clock_end(start).to_int64(), }
}

///|
fn literal_holds(values : Array[Int32], lit : @src.Literal) -> Bool {
  values[lit.variable] == (if lit.negated { -1 } else { 1 })
}

///|
fn check_model(
  clauses : Array[@src.Clause],
  assumptions : Array[@src.Literal],
  model : Array[@src.Literal],
) -> Unit raise {
  let values = Array::make(model.length() + 1, 0)
  for lit in model {
    guard lit.variable > 0 &&
      lit.variable < values.length() &&
      values[lit.variable] == 0 else {
      fail("invalid model variable: \{lit.variable}")
    }
    values[lit.variable] = if lit.negated { -1 } else { 1 }
  }
  for index, clause in clauses {
    let mut satisfied = false
    for lit in clause.literals {
      if lit.variable < values.length() && literal_holds(values, lit) {
        satisfied = true
        break
      }
    }
    guard satisfied else { fail("model violates original clause \{index + 1}") }
  }
  for lit in assumptions {
    guard lit.variable < values.length() && literal_holds(values, lit) else {
      fail("model violates assumption on variable \{lit.variable}")
    }
  }
}

///|
fn check_core(
  clauses : Array[@src.Clause],
  assumptions : Array[@src.Literal],
  core : Array[@src.Literal],
) -> Unit raise {
  let seen : Array[@src.Literal] = []
  for lit in core {
    guard assumptions.contains(lit) && !seen.contains(lit) else {
      fail("core is not a duplicate-free subset of the assumptions")
    }
    seen.push(lit)
  }
  let (result, _) = @src.solve_without_proof(
    with_units(clauses, core),
    budget~,
    max_learnts~,
  )
  guard result is @src.Unsat else {
    fail("formula with only the returned core must be UNSAT")
  }
}

///|
fn check_round(
  step : Step,
  clauses : Array[@src.Clause],
  measured : Round,
) -> Unit raise {
  match measured.result {
    Sat(model) => {
      guard step.expect_sat else { fail("expected UNSAT, got SAT") }
      if measured.core is Some(core) {
        guard core.is_empty() else { fail("SAT unexpectedly returned a core") }
      }
      check_model(clauses, step.assumptions, model)
    }
    Unsat => {
      guard !step.expect_sat else { fail("expected SAT, got UNSAT") }
      if measured.core is Some(core) {
        check_core(clauses, step.assumptions, core)
      }
    }
    Unknown(reason) => fail("unexpected UNKNOWN: \{reason}")
  }
}

///|
fn check_sample(
  steps : Array[Step],
  sample : Sample,
  path : String,
) -> Unit raise {
  let clauses : Array[@src.Clause] = []
  for index, step in steps {
    for clause in step.additions {
      clauses.push(clause)
    }
    check_round(step, clauses, sample.rounds[index]) catch {
      error => fail("\{path} round \{index + 1}: \{error}")
    }
  }
}

///|
fn check_counts(
  reference : Sample,
  sample : Sample,
  path : String,
) -> Unit raise {
  for index, actual in sample.rounds {
    let expected = reference.rounds[index]
    guard actual.stats == expected.stats && actual.retained == expected.retained else {
      fail("\{path} round \{index + 1}: search counts changed between samples")
    }
  }
}

///|
/// MoonBit core 的 `join` 在 native release 下对单元素字符串数组会崩溃
/// （moonc v1.0.0-rc1+3c0520448），这里手写拼接以保持基准可在 release 运行。
fn join_items(items : Array[String], separator : String) -> String {
  let builder = StringBuilder()
  for index, item in items {
    if index > 0 {
      builder.write_string(separator)
    }
    builder.write_string(item)
  }
  builder.to_string()
}

///|
fn format_literals(literals : Array[@src.Literal]) -> String {
  let signed = literals.map(lit => {
    if lit.negated {
      "-\{lit.variable}"
    } else {
      lit.variable.to_string()
    }
  })
  "[" + join_items(signed, ",") + "]"
}

///|
fn format_ms(us : Int64) -> String {
  let fractional = (us % 1000L).to_string().pad_start(3, '0')
  "\{us / 1000L}.\{fractional}"
}

///|
fn print_rounds(
  steps : Array[Step],
  incremental : Sample,
  fresh : Sample,
) -> Unit {
  let mut clause_count = 0
  for index, step in steps {
    clause_count += step.additions.length()
    println(
      "round=\{index + 1} added=\{step.additions.length()} clauses=\{clause_count} assumptions=\{format_literals(step.assumptions)}",
    )
    print_round("incremental", incremental.rounds[index])
    print_round("fresh", fresh.rounds[index])
  }
}

///|
fn print_round(path : String, round : Round) -> Unit {
  let status = match round.result {
    Sat(model) => "status=SAT model=valid model_literals=\{model.length()}"
    Unsat => "status=UNSAT"
    Unknown(_) => "status=UNKNOWN"
  }
  let core = match round.core {
    Some(literals) => format_literals(literals)
    None => "n/a"
  }
  let retained = match round.retained {
    Some(count) => count.to_string()
    None => "n/a"
  }
  let stats = round.stats
  println(
    "  \{path} \{status} core=\{core} decisions=\{stats.decisions} " +
    "propagations=\{stats.propagations} conflicts=\{stats.conflicts} restarts=\{stats.restarts} " +
    "learnt=\{stats.learnt_clauses} deleted=\{stats.deleted_clauses} " +
    "peak_learnt=\{stats.peak_learnt_clauses} retained=\{retained}",
  )
}

///|
fn print_summary(path : String, sample : Sample, walls : Array[Int64]) -> Unit {
  let mut decisions = 0
  let mut propagations = 0
  let mut conflicts = 0
  let mut restarts = 0
  let mut learnt = 0
  let mut deleted = 0
  let mut peak_learnt = 0
  for round in sample.rounds {
    let stats = round.stats
    decisions += stats.decisions
    propagations += stats.propagations
    conflicts += stats.conflicts
    restarts += stats.restarts
    learnt += stats.learnt_clauses
    deleted += stats.deleted_clauses
    peak_learnt = peak_learnt.max(stats.peak_learnt_clauses)
  }
  let sorted = walls.copy()
  sorted.sort()
  let median = format_ms(sorted[sorted.length() / 2])
  let joined = join_items(walls.map(format_ms), ",")
  println(
    "total path=\{path} decisions=\{decisions} propagations=\{propagations} conflicts=\{conflicts} " +
    "restarts=\{restarts} learnt=\{learnt} deleted=\{deleted} peak_learnt=\{peak_learnt} " +
    "wall_ms_median=\{median} wall_ms_samples=[\{joined}]",
  )
}

///|
fn main {
  let steps = workload()
  let incremental = run_incremental(steps)
  let fresh = run_fresh(steps)
  check_sample(steps, incremental, "incremental warmup")
  check_sample(steps, fresh, "fresh warmup")
  let incremental_walls : Array[Int64] = []
  let fresh_walls : Array[Int64] = []
  for repeat in 0..<repetitions {
    // Start the first measured pair in the reverse order of the warmup.
    let (next_incremental, next_fresh) = if repeat % 2 == 0 {
      let next_fresh = run_fresh(steps)
      (run_incremental(steps), next_fresh)
    } else {
      let next_incremental = run_incremental(steps)
      (next_incremental, run_fresh(steps))
    }
    check_sample(steps, next_incremental, "incremental")
    check_sample(steps, next_fresh, "fresh")
    check_counts(incremental, next_incremental, "incremental")
    check_counts(fresh, next_fresh, "fresh")
    incremental_walls.push(next_incremental.wall_us)
    fresh_walls.push(next_fresh.wall_us)
  }
  println(
    "workload=guarded-pigeonhole pigeons=\{pigeons} holes=\{holes} budget=\{budget} max_learnts=\{max_learnts} warmups=1 repetitions=\{repetitions}",
  )
  print_rounds(steps, incremental, fresh)
  print_summary("incremental", incremental, incremental_walls)
  print_summary("fresh", fresh, fresh_walls)
}
