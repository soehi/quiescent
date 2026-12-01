///|
/// 单次命令执行的结果；测试或嵌入调用无需终止进程。
pub enum Command {
  Help
  Exit(Int32)
}

///|
struct Options {
  mut file : String?
  mut budget : Int32
  mut proof : Bool
  mut quiet : Bool
}

///|
extern "C" fn process_arguments() -> FixedArray[String] = "moonbit_rt_get_cli_args"

///|
/// 某些 rc1 原生运行时把 argv 的 UTF-8 字节按 UTF-16 解码。
/// 检测到宽字符或内嵌 NUL 时，把每个码点拆回低/高字节恢复 ASCII 参数。
fn normalize_argument(argument : String) -> String {
  let mut corrupted = false
  for ch in argument {
    let code = ch.to_int()
    if code > 255 || code == 0 {
      corrupted = true
      break
    }
  }
  if !corrupted {
    return argument
  }
  let out = StringBuilder()
  for ch in argument {
    let code = ch.to_int()
    let low = code & 0xFF
    let high = (code >> 8) & 0xFF
    if low != 0 {
      out.write_char(low.unsafe_to_char())
    }
    if high != 0 {
      out.write_char(high.unsafe_to_char())
    }
  }
  out.to_string()
}

///|
#borrow(path, mode)
extern "C" fn process_open(path : Bytes, mode : Bytes) -> Bytes = "fopen"

///|
#borrow(buffer, stream)
extern "C" fn process_read(
  buffer : Bytes,
  size : Int32,
  count : Int32,
  stream : Bytes,
) -> Int32 = "fread"

///|
extern "C" fn process_putchar(value : Int32) -> Int32 = "putchar"

///|
extern "C" fn process_getchar() -> Int32 = "getchar"

///|
#borrow(stream)
extern "C" fn process_close(stream : Bytes) -> Int32 = "fclose"

///|
#borrow(stream)
extern "C" fn process_error(stream : Bytes) -> Int32 = "ferror"

///|
extern "C" fn process_exit(code : Int32) -> Unit = "exit"

///|
fn print_text(text : String) -> Unit {
  for byte in @utf8.encode(text) {
    ignore(process_putchar(byte.to_int()))
  }
}

///|
fn print_error(text : String) -> Unit {
  for byte in @utf8.encode(text) {
    ignore(process_putchar(byte.to_int()))
  }
}

///|
fn print_help() -> Unit {
  print_text(
    "Usage: quiescent <command> [options]\n" +
    "\n" +
    "Commands:\n" +
    "  solve [--budget N] [--proof] [--quiet] [FILE|-]\n" +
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
    "  --proof     Print learned clauses as DIMACS comments\n" +
    "  --quiet     Suppress SAT/UNSAT/UNKNOWN status lines\n" +
    "  -h, --help  Show this help\n" +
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
fn stats_line(stats : @src.Statistics) -> String {
  "c stats decisions=\{stats.decisions} propagations=\{stats.propagations} " +
  "conflicts=\{stats.conflicts} restarts=\{stats.restarts} learnt=\{stats.learnt_clauses}\n"
}

///|
fn parse_budget(text : String) -> Int32 raise {
  if text.is_empty() {
    raise Failure("--budget requires a non-negative integer")
  }
  let mut value = 0
  for ch in text {
    let digit = ch.to_int() - '0'.to_int()
    if digit < 0 || digit > 9 {
      raise Failure(
        "invalid --budget value '\{text}': expected a non-negative integer",
      )
    }
    if value > (2_147_483_647 - digit) / 10 {
      raise Failure("--budget value '\{text}' exceeds Int range")
    }
    value = value * 10 + digit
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
) -> Unit {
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
  print_text(stats_line(stats))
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
fn read_stream(stream : Bytes, name : String) -> String raise {
  let output = StringBuilder()
  let chunk = Bytes::make(65_536, b'\x00')
  while true {
    let count = process_read(chunk, 1, chunk.length(), stream)
    if count == 0 {
      break
    }
    output.write_string(@utf8.decode_lossy(chunk[:count]))
  }
  if process_error(stream) != 0 {
    raise Failure("failed to read '\{name}'")
  }
  output.to_string()
}

///|
fn read_source(path : String?) -> String raise {
  match path {
    None | Some("-") => {
      let input : Array[Byte] = []
      while true {
        let value = process_getchar()
        if value == -1 {
          break
        }
        input.push(value.to_byte())
      }
      @utf8.decode_lossy(Bytes::from_array(input))
    }
    Some(file) => {
      let stream = process_open(@utf8.encode(file), @utf8.encode("rb"))
      if stream.length() == 0 {
        raise Failure("cannot open '\{file}'")
      }
      let result = read_stream(stream, file)
      ignore(process_close(stream))
      result
    }
  }
}

///|
fn command_solve(arguments : Array[String]) -> Command raise {
  let options : Options = {
    file: None,
    budget: 100_000,
    proof: false,
    quiet: false,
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
          options.budget = parse_budget(arguments[index])
        }
        "--proof" => options.proof = true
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
  let clauses = @src.parse_dimacs(read_source(options.file))
  let (result, stats, proof) = @src.solve(clauses, budget=options.budget)
  write_solve_result(result, stats, proof, options.proof, options.quiet)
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
  let (result, stats, proof) = @src.solve(clauses)
  match result {
    Sat(model) => print_text(render_sudoku(model))
    Unsat => print_text("UNSAT\n")
    Unknown(reason) => print_text("UNKNOWN: \{reason}\n")
  }
  print_text(stats_line(stats))
  ignore(proof)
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
  let (result, stats, proof) = @src.solve(clauses)
  match result {
    Sat(model) => print_text(render_queens(puzzle.size, model))
    Unsat => print_text("UNSAT\n")
    Unknown(reason) => print_text("UNKNOWN: \{reason}\n")
  }
  print_text(stats_line(stats))
  ignore(proof)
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
fn execute(arguments : Array[String]) -> Command raise {
  if arguments.length() == 0 {
    return Help
  }
  match arguments[0] {
    "-h" | "--help" | "help" => Help
    "solve" => command_solve(arguments[1:].to_owned())
    "sudoku" => command_sudoku(arguments[1:].to_owned())
    "queens" => command_queens(arguments[1:].to_owned())
    "encode" => command_encode(arguments[1:].to_owned())
    command => raise Failure("unknown command '\{command}' (try --help)")
  }
}

///|
fn main {
  let raw_arguments = process_arguments()
  let arguments : Array[String] = []
  for argument in raw_arguments {
    arguments.push(normalize_argument(argument))
  }
  let status = execute(arguments[1:].to_owned()) catch {
    @src.ParseError(message) => {
      print_error("quiescent: error: \{message}\n")
      process_exit(2)
      Help
    }
    error => {
      print_error("quiescent: error: \{error}\n")
      process_exit(2)
      Help
    }
  }
  match status {
    Help => {
      print_help()
      process_exit(0)
    }
    Exit(code) => process_exit(code)
  }
}
