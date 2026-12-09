///|
/// 单次命令执行的结果；测试或嵌入调用无需终止进程。
pub enum Command {
  Help
  Exit(Int32)
}

///|
/// `--version` 的唯一版本来源。发布时与 `moon.mod` 的 `version` 同步递增。
/// `cmd/main/main_test.mbt` 读取 `moon.mod` 并断言两者逐字相同，因此 release
/// 构建（`release.yml` 冒烟 `dist/quiescent --version`）不会自报与 `moon.mod`
/// 不一致的版本（0.9.0 曾自报 `0.9.0-rc1`）。
pub const QUIESCENT_VERSION : String = "0.9.2"

///|
pub fn version_line() -> String {
  "quiescent \{QUIESCENT_VERSION}\n"
}

///|
struct Options {
  mut file : String?
  mut budget : Int32
  mut max_learnts : Int32
  mut hard_max_learnts : Int32
  mut bounded_preprocess : Bool
  mut timeout_ms : Int32?
  mut proof : Bool
  mut drup : Bool
  mut json : Bool
  mut quiet : Bool
  mut ema : Bool
  mut ema_alpha : Double?
  mut inprocessing : Bool
}

///|
#borrow(path)
extern "C" fn open_input(path : Bytes) -> UInt64 = "quiescent_open_input"

///|
#borrow(buffer)
extern "C" fn read_input(
  handle : UInt64,
  buffer : FixedArray[Byte],
  length : Int32,
) -> Int32 = "quiescent_read_input"

///|
extern "C" fn close_input(handle : UInt64) -> Unit = "quiescent_close_input"

///|
#borrow(buffer)
extern "C" fn write_output(
  buffer : Bytes,
  length : Int32,
  diagnostic : Int32,
) -> Int32 = "quiescent_write_output"

///|
extern "C" fn flush_output() -> Int32 = "quiescent_flush_output"

///|
/// 进程峰值常驻内存（KB）；不可用时返回负数。
extern "C" fn peak_rss_kb() -> Int64 = "quiescent_peak_rss_kb"

///|
extern "C" fn process_exit(code : Int32) -> Unit = "exit"

///|
fn print_text(text : String) -> Unit raise {
  let bytes = @utf8.encode(text)
  if write_output(bytes, bytes.length(), 0) != 0 {
    raise Failure("cannot write to stdout")
  }
}

///|
fn print_error(text : String) -> Unit {
  let bytes = @utf8.encode(text)
  ignore(write_output(bytes, bytes.length(), 1))
}

///|
fn print_help() -> Unit raise {
  print_text(
    "Usage: quiescent <command> [options]\n" +
    "\n" +
    "Commands:\n" +
    "  solve [--budget N] [--max-learnts N] [--hard-max-learnts N] [--timeout-ms N] [--inprocessing] [--bounded-preprocess] [--ema [--ema-alpha FLOAT]] [--proof | --drup | --json] [--quiet] [FILE|-]\n" +
    "      Solve a DIMACS CNF file (default: stdin).\n" +
    "  sudoku [FILE|-]\n" +
    "      Solve a 9x9 sudoku (0 or blank means empty).\n" +
    "  queens N\n" +
    "      Solve the N queens puzzle.\n" +
    "  encode sudoku [FILE|-]\n" +
    "      Print the sudoku CNF as DIMACS.\n" +
    "  encode queens N\n" +
    "      Print the N queens CNF as DIMACS.\n" +
    "\n" +
    "Options:\n" +
    "  --budget N  Conflict budget (default: 100000)\n" +
    "  --max-learnts N  Reduction target for learned clauses (default: 20000)\n" +
    "  --hard-max-learnts N  Hard cap on live learned clauses (default: 0 = off);\n" +
    "              over the cap returns UNKNOWN (exit 1) instead of growing\n" +
    "  --inprocessing  Enable proof-safe search-time learned-clause cleanup\n" +
    "                  (default off; only deletes tautological or root-satisfied\n" +
    "                  unlocked learned clauses and deduplicates literals)\n" +
    "  --bounded-preprocess  Enable bounded SSR and variable elimination (no proof)\n" +
    "  --timeout-ms N  Wall-clock deadline in milliseconds, including input\n" +
    "                  parsing; returns UNKNOWN (exit 1) when exhausted\n" +
    "  --proof     Print learned clauses as DIMACS comments\n" +
    "  --drup      Stream only DRUP to stdout; complete with exit code 20\n" +
    "  --json      Print one JSON object with result, model and statistics\n" +
    "  --ema       Enable deterministic EMA variable activity (default alpha: 0.1)\n" +
    "  --ema-alpha FLOAT  Set EMA coefficient; requires 0 < FLOAT <= 1 and\n" +
    "              implies --ema. Invalid values exit with code 2.\n" +
    "  --quiet     Suppress SAT/UNSAT/UNKNOWN status lines\n" +
    "  -h, --help  Show this help\n" +
    "  -V, --version  Show version\n" +
    "\n" +
    "Exit codes: SAT 10, UNSAT 20, UNKNOWN 1, usage/I/O error 2, success 0.",
  )
}

///|
fn signed_literal(lit : @src.Literal) -> String {
  if lit.negated {
    "-" + lit.variable.to_string()
  } else {
    lit.variable.to_string()
  }
}

///|
fn literal_line(prefix : String, literals : Array[@src.Literal]) -> String {
  let output = StringBuilder()
  output.write_string(prefix)
  for lit in literals {
    output.write_char(' ')
    output.write_string(signed_literal(lit))
  }
  output.write_string(" 0\n")
  output.to_string()
}

///|
fn stats_line(
  stats : @src.Statistics,
  max_learnts : Int32,
  show_limit : Bool,
) -> String {
  let limit = if show_limit { " max_learnts=\{max_learnts}" } else { "" }
  "c stats decisions=\{stats.decisions} propagations=\{stats.propagations} " +
  "conflicts=\{stats.conflicts} restarts=\{stats.restarts} learnt=\{stats.learnt_clauses} " +
  "deleted=\{stats.deleted_clauses} peak_learnt=\{stats.peak_learnt_clauses} " +
  "preprocessed_clauses=\{stats.preprocessed_clauses} preprocessed_literals=\{stats.preprocessed_literals} " +
  "eliminated_variables=\{stats.eliminated_variables}\{limit}\n"
}

///|
/// 求解诊断：统计行加上进程峰值内存。内存统计覆盖整个进程生命周期。
/// `show_limit` 为真时在统计行末尾附带本次使用的学习库精简目标（--quiet 之外）。
fn diagnostics(
  stats : @src.Statistics,
  max_learnts~ : Int32 = 20_000,
  show_limit~ : Bool = false,
) -> String {
  let line = stats_line(stats, max_learnts, show_limit)
  let memory = peak_rss_kb()
  if memory < 0 {
    line
  } else {
    line + "c memory peak_rss_kb=\{memory}\n"
  }
}

///|
fn write_json_text(output : StringBuilder, text : String) -> Unit {
  output.write_char('"')
  for ch in text {
    match ch {
      '"' => output.write_string("\\\"")
      '\\' => output.write_string("\\\\")
      '\n' => output.write_string("\\n")
      '\r' => output.write_string("\\r")
      '\t' => output.write_string("\\t")
      _ => output.write_char(ch)
    }
  }
  output.write_char('"')
}

///|
/// 单行 JSON 报告：结果、SAT 模型、统计与进程峰值内存。退出码保持 10/20/1。
fn json_report(result : @src.SolveResult, stats : @src.Statistics) -> String {
  let out = StringBuilder()
  out.write_string("{\"result\":")
  match result {
    Sat(model) => {
      out.write_string("\"sat\",\"model\":[")
      let mut first = true
      for lit in model {
        if !first {
          out.write_char(',')
        }
        first = false
        out.write_string(signed_literal(lit))
      }
      out.write_char(']')
    }
    Unsat => out.write_string("\"unsat\"")
    Unknown(reason) => {
      out.write_string("\"unknown\",\"reason\":")
      write_json_text(out, reason)
    }
  }
  out.write_string(",\"stats\":{\"decisions\":\{stats.decisions}")
  out.write_string(",\"propagations\":\{stats.propagations}")
  out.write_string(",\"conflicts\":\{stats.conflicts}")
  out.write_string(",\"restarts\":\{stats.restarts}")
  out.write_string(",\"learnt_clauses\":\{stats.learnt_clauses}")
  out.write_string(",\"deleted_clauses\":\{stats.deleted_clauses}")
  out.write_string(",\"peak_learnt_clauses\":\{stats.peak_learnt_clauses}")
  out.write_string(",\"preprocessed_clauses\":\{stats.preprocessed_clauses}")
  out.write_string(",\"preprocessed_literals\":\{stats.preprocessed_literals}")
  out.write_string(",\"eliminated_variables\":\{stats.eliminated_variables}}")
  let memory = peak_rss_kb()
  if memory >= 0 {
    out.write_string(",\"peak_rss_kb\":\{memory}")
  }
  out.write_string("}\n")
  out.to_string()
}

///|
fn parse_nonnegative(text : String, option : String) -> Int32 raise {
  if text.is_empty() {
    raise Failure("\{option} requires a non-negative integer")
  }
  let mut value = 0
  for ch in text {
    let digit = ch.to_int() - '0'.to_int()
    if digit < 0 || digit > 9 {
      raise Failure(
        "invalid \{option} value '\{text}': expected a non-negative integer",
      )
    }
    if value > (2_147_483_647 - digit) / 10 {
      raise Failure("\{option} value '\{text}' exceeds Int range")
    }
    value = value * 10 + digit
  }
  value
}

///|
/// 解析严格位于 `(0, 1]` 的 EMA 系数。NaN、无穷、0、负数与越界值均返回
/// 用法错误（退出码 2）。
fn parse_ema_alpha(text : String, option : String) -> Double raise {
  let value = @string.parse_double(text) catch {
    _ =>
      raise Failure(
        "invalid \{option} value '\{text}': expected a number in (0, 1]",
      )
  }
  if value.is_nan() || value <= 0.0 || value > 1.0 {
    raise Failure(
      "invalid \{option} value '\{text}': expected a number in (0, 1]",
    )
  }
  value
}

///|
fn split_whitespace(text : StringView) -> Array[StringView] {
  let words : Array[StringView] = []
  let current = StringBuilder()
  for ch in text {
    if ch.is_whitespace() {
      if !current.is_empty() {
        words.push(current.to_string().to_string_view())
        current.reset()
      }
    } else {
      current.write_char(ch)
    }
  }
  if !current.is_empty() {
    words.push(current.to_string().to_string_view())
  }
  words
}

///|
fn parse_sudoku(source : String) -> @src.Sudoku raise {
  let mut rows = 0
  let values : Array[Int32] = []
  let mut row_width : Int32? = None
  let mut line_number = 0
  for raw_line in source.split("\n") {
    line_number += 1
    let line = raw_line.trim().trim(chars="#;").trim()
    if line.is_empty() {
      continue
    }
    let cells = split_whitespace(line)
    if row_width is Some(width) && width != cells.length() {
      raise Failure(
        "sudoku line \{line_number}: expected \{width} cells, found \{cells.length()}",
      )
    }
    row_width = Some(cells.length())
    rows += 1
    if rows > 9 {
      raise Failure("sudoku must contain at most 9 rows")
    }
    for cell in cells {
      let parsed = if cell == "." {
        0
      } else {
        @string.parse_int(cell) catch {
          _ =>
            raise Failure("sudoku line \{line_number}: invalid cell '\{cell}'")
        }
      }
      if parsed < 0 || parsed > 9 {
        raise Failure(
          "sudoku line \{line_number}: cell '\{cell}' is outside 0..9",
        )
      }
      values.push(parsed)
    }
  }
  if rows == 0 {
    raise Failure("sudoku input is empty")
  }
  if rows != 9 || values.length() != 81 {
    raise Failure(
      "sudoku must contain exactly 9 rows and 81 cells (found \{rows} rows, \{values.length()} cells)",
    )
  }
  @src.sudoku(9, values)
}

///|
fn parse_queens_size(text : String) -> @src.NQueens raise {
  let parsed = @string.parse_int(text.to_string_view()) catch {
    _ => raise Failure("queens N: invalid integer '\{text}'")
  }
  if parsed < 0 {
    raise Failure("queens N: N must be non-negative")
  }
  @src.n_queens(parsed)
}

///|
fn render_sudoku(model : Array[@src.Literal]) -> String {
  let values = Array::make(81, 0)
  for lit in model {
    if !lit.negated && lit.variable >= 1 && lit.variable <= 729 {
      let cell = (lit.variable - 1) / 9
      let value = (lit.variable - 1) % 9 + 1
      values[cell] = value
    }
  }
  let output = StringBuilder()
  for row in 0..<9 {
    for col in 0..<9 {
      if col > 0 {
        output.write_char(' ')
      }
      output.write_string(values[row * 9 + col].to_string())
    }
    output.write_char('\n')
  }
  output.to_string()
}

///|
fn render_queens(size : Int32, model : Array[@src.Literal]) -> String {
  let occupied = Array::make(size * size, false)
  for lit in model {
    if !lit.negated && lit.variable >= 1 && lit.variable <= size * size {
      occupied[lit.variable - 1] = true
    }
  }
  let output = StringBuilder()
  for row in 0..<size {
    for col in 0..<size {
      output.write_string(if occupied[row * size + col] { "Q " } else { ". " })
    }
    output.write_char('\n')
  }
  output.to_string()
}

///|
fn write_solve_result(
  result : @src.SolveResult,
  stats : @src.Statistics,
  proof : Array[@src.ProofStep],
  proof_enabled : Bool,
  quiet : Bool,
  max_learnts : Int32,
) -> Unit raise {
  match result {
    Sat(model) => {
      if !quiet {
        print_text("SAT\n")
      }
      print_text(literal_line("v", model))
    }
    Unsat => if !quiet { print_text("UNSAT\n") }
    Unknown(reason) => if !quiet { print_text("UNKNOWN: \{reason}\n") }
  }
  print_text(diagnostics(stats, max_learnts~, show_limit=!quiet))
  if proof_enabled {
    let out = StringBuilder()
    for step in proof {
      match step {
        Add(literals) => out.write_string(literal_line("c learned", literals))
        Final => out.write_string("c unsat\n")
      }
    }
    print_text(out.to_string())
  }
}

///|
fn result_exit_code(result : @src.SolveResult) -> Int32 {
  match result {
    Sat(_) => 10
    Unsat => 20
    Unknown(_) => 1
  }
}

///|
pub fn read_source(path : String?) -> String raise {
  let handle = match path {
    None | Some("-") => 0UL
    Some(file) => {
      let handle = open_input(@utf8.encode(file + "\u0000"))
      if handle == 0UL {
        raise Failure("cannot open input '\{file}'")
      }
      handle
    }
  }
  defer close_input(handle)
  let source : Array[Byte] = []
  let buffer = FixedArray::make(16_384, b'\x00')
  while true {
    let count = read_input(handle, buffer, buffer.length())
    if count < 0 {
      raise Failure("cannot read input")
    }
    if count == 0 {
      break
    }
    for i in 0..<count {
      source.push(buffer[i])
    }
  }
  @utf8.decode_lossy(Bytes::from_array(source))
}

///|
fn command_solve(arguments : Array[String]) -> Command raise {
  let options : Options = {
    file: None,
    budget: 100_000,
    max_learnts: 20_000,
    hard_max_learnts: 0,
    bounded_preprocess: false,
    timeout_ms: None,
    proof: false,
    drup: false,
    json: false,
    quiet: false,
    ema: false,
    ema_alpha: None,
    inprocessing: false,
  }
  let mut positional_only = false
  let mut index = 0
  while index < arguments.length() {
    let argument = arguments[index]
    if positional_only {
      if options.file is Some(_) {
        raise Failure("solve accepts at most one FILE")
      }
      options.file = Some(argument)
    } else {
      match argument {
        "--" => positional_only = true
        "--budget" => {
          index += 1
          if index >= arguments.length() {
            raise Failure("--budget requires a value")
          }
          options.budget = parse_nonnegative(arguments[index], "--budget")
        }
        "--max-learnts" => {
          index += 1
          if index >= arguments.length() {
            raise Failure("--max-learnts requires a value")
          }
          options.max_learnts = parse_nonnegative(
            arguments[index],
            "--max-learnts",
          )
        }
        "--hard-max-learnts" => {
          index += 1
          if index >= arguments.length() {
            raise Failure("--hard-max-learnts requires a value")
          }
          options.hard_max_learnts = parse_nonnegative(
            arguments[index],
            "--hard-max-learnts",
          )
        }
        "--timeout-ms" => {
          index += 1
          if index >= arguments.length() {
            raise Failure("--timeout-ms requires a value")
          }
          options.timeout_ms = Some(
            parse_nonnegative(arguments[index], "--timeout-ms"),
          )
        }
        "--inprocessing" => options.inprocessing = true
        "--bounded-preprocess" => options.bounded_preprocess = true
        "--proof" => options.proof = true
        "--drup" => options.drup = true
        "--json" => options.json = true
        "--ema" => options.ema = true
        "--ema-alpha" => {
          index += 1
          if index >= arguments.length() {
            raise Failure("--ema-alpha requires a value")
          }
          options.ema_alpha = Some(
            parse_ema_alpha(arguments[index], "--ema-alpha"),
          )
          options.ema = true
        }
        "--quiet" => options.quiet = true
        "-h" | "--help" => return Help
        _ => {
          if argument.has_prefix("-") && argument != "-" {
            raise Failure("unknown solve option '\{argument}'")
          }
          if options.file is Some(_) {
            raise Failure("solve accepts at most one FILE")
          }
          options.file = Some(argument)
        }
      }
    }
    index += 1
  }
  if options.proof && options.drup {
    raise Failure("--proof and --drup are mutually exclusive")
  }
  if options.json && (options.proof || options.drup) {
    raise Failure("--json cannot be combined with --proof or --drup")
  }
  if options.bounded_preprocess && (options.proof || options.drup) {
    raise Failure(
      "--bounded-preprocess cannot be combined with --proof or --drup",
    )
  }
  // `--ema` 默认 alpha 0.1；`--ema-alpha` 已在解析时校验并隐含 `--ema`。
  let ema_alpha = if options.ema {
    match options.ema_alpha {
      Some(alpha) => alpha
      None => 0.1
    }
  } else {
    0.0
  }
  // 截止时间在读取输入前建立，因此包含文件读取与 DIMACS 解析时间。
  let deadline = match options.timeout_ms {
    Some(ms) => Some(@src.make_deadline(milliseconds=ms))
    None => None
  }
  let clauses = @src.parse_dimacs(read_source(options.file))
  if options.drup {
    let (result, stats) = @src.solve_with_drup(
      clauses,
      emit=print_text,
      budget=options.budget,
      deadline~,
      max_learnts=options.max_learnts,
      ema_alpha~,
      hard_max_learnts=options.hard_max_learnts,
      inprocessing=options.inprocessing,
    )
    if flush_output() != 0 {
      raise Failure("cannot flush DRUP to stdout")
    }
    print_error(
      diagnostics(
        stats,
        max_learnts=options.max_learnts,
        show_limit=!options.quiet,
      ),
    )
    if result is @src.Unknown(reason) && !options.quiet {
      print_error("UNKNOWN: \{reason}\n")
    }
    return Exit(result_exit_code(result))
  }
  let (result, stats, proof) = if options.proof {
    @src.solve(
      clauses,
      budget=options.budget,
      deadline~,
      max_learnts=options.max_learnts,
      ema_alpha~,
      hard_max_learnts=options.hard_max_learnts,
      inprocessing=options.inprocessing,
    )
  } else {
    let (result, stats) = @src.solve_without_proof(
      clauses,
      budget=options.budget,
      deadline~,
      max_learnts=options.max_learnts,
      bounded_preprocess=options.bounded_preprocess,
      ema_alpha~,
      hard_max_learnts=options.hard_max_learnts,
      inprocessing=options.inprocessing,
    )
    (result, stats, [])
  }
  if options.json {
    print_text(json_report(result, stats))
  } else {
    write_solve_result(
      result,
      stats,
      proof,
      options.proof,
      options.quiet,
      options.max_learnts,
    )
  }
  Exit(result_exit_code(result))
}

///|
fn command_sudoku(arguments : Array[String]) -> Command raise {
  if arguments == ["-h"] || arguments == ["--help"] {
    return Help
  }
  if arguments.length() > 1 {
    raise Failure("usage: quiescent sudoku [FILE|-]")
  }
  let path = if arguments.length() == 0 { None } else { Some(arguments[0]) }
  let sudoku = parse_sudoku(read_source(path))
  let (clauses, _) = @src.encode_sudoku(sudoku)
  let (result, stats) = @src.solve_without_proof(clauses)
  match result {
    Sat(model) => print_text(render_sudoku(model))
    Unsat => print_text("UNSAT\n")
    Unknown(reason) => print_text("UNKNOWN: \{reason}\n")
  }
  print_text(diagnostics(stats))
  Exit(result_exit_code(result))
}

///|
fn command_queens(arguments : Array[String]) -> Command raise {
  if arguments == ["-h"] || arguments == ["--help"] {
    return Help
  }
  if arguments.length() != 1 {
    raise Failure("usage: quiescent queens N")
  }
  let puzzle = parse_queens_size(arguments[0])
  let (clauses, _) = @src.encode_n_queens(puzzle)
  let (result, stats) = @src.solve_without_proof(clauses)
  match result {
    Sat(model) => print_text(render_queens(puzzle.size, model))
    Unsat => print_text("UNSAT\n")
    Unknown(reason) => print_text("UNKNOWN: \{reason}\n")
  }
  print_text(diagnostics(stats))
  Exit(result_exit_code(result))
}

///|
fn command_encode(arguments : Array[String]) -> Command raise {
  if arguments == ["-h"] || arguments == ["--help"] {
    return Help
  }
  if arguments.length() == 0 {
    raise Failure("usage: quiescent encode (sudoku [FILE|-] | queens N)")
  }
  let kind = arguments[0]
  let rest = arguments[1:].to_owned()
  let (clauses, num_variables) = match kind {
    "sudoku" => {
      if rest.length() > 1 {
        raise Failure("usage: quiescent encode sudoku [FILE|-]")
      }
      let path = if rest.length() == 0 { None } else { Some(rest[0]) }
      @src.encode_sudoku(parse_sudoku(read_source(path)))
    }
    "queens" => {
      if rest.length() != 1 {
        raise Failure("usage: quiescent encode queens N")
      }
      @src.encode_n_queens(parse_queens_size(rest[0]))
    }
    _ =>
      raise Failure("unknown encode kind '\{kind}': expected sudoku or queens")
  }
  print_text(@src.format_dimacs(clauses, num_variables))
  Exit(0)
}

///|
pub fn execute(arguments : Array[String]) -> Command raise {
  if arguments.length() == 0 {
    return Help
  }
  match arguments[0] {
    "-h" | "--help" | "help" => Help
    "-V" | "--version" | "version" => {
      print_text(version_line())
      Exit(0)
    }
    "solve" => command_solve(arguments[1:].to_owned())
    "sudoku" => command_sudoku(arguments[1:].to_owned())
    "queens" => command_queens(arguments[1:].to_owned())
    "encode" => command_encode(arguments[1:].to_owned())
    command => raise Failure("unknown command '\{command}' (try --help)")
  }
}

///|
fn main {
  let arguments = @env.args()
  let code = try {
    match execute(arguments[1:].to_owned()) {
      Help => {
        print_help()
        0
      }
      Exit(code) => code
    }
  } catch {
    @src.ParseError(message) => {
      print_error("quiescent: error: \{message}\n")
      2
    }
    error => {
      print_error("quiescent: error: \{error}\n")
      2
    }
  }
  if flush_output() != 0 && code != 2 {
    print_error("quiescent: error: cannot flush stdout\n")
    process_exit(2)
  } else {
    process_exit(code)
  }
}
