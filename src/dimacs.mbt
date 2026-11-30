///|
/// DIMACS CNF 解析与格式化。
priv struct DimacsParser {
  source : String
  mut offset : Int32
  mut line : Int32
  mut column : Int32
  mut token_offset : Int32
  mut token_line : Int32
  mut token_column : Int32
}

///|
fn DimacsParser::new(source : String) -> DimacsParser {
  {
    source,
    offset: 0,
    line: 1,
    column: 1,
    token_offset: 0,
    token_line: 1,
    token_column: 1,
  }
}

///|
fn DimacsParser::peek(self : DimacsParser) -> Char? {
  self.source.get_char(self.offset)
}

///|
fn DimacsParser::advance(self : DimacsParser) -> Unit {
  if self.peek() is Some('\n') {
    self.line += 1
    self.column = 1
  } else {
    self.column += 1
  }
  self.offset += 1
}

///|
fn DimacsParser::skip_whitespace(self : DimacsParser) -> Unit {
  while self.peek() is Some(ch) {
    if !ch.is_whitespace() {
      break
    }
    self.advance()
  }
}

///|
fn DimacsParser::at_error(self : DimacsParser, message : String) -> ParseError {
  ParseError(
    "line " +
    self.line.to_string() +
    ", column " +
    self.column.to_string() +
    " (byte offset " +
    self.offset.to_string() +
    "): " +
    message,
  )
}

///|
fn DimacsParser::at_token_error(
  self : DimacsParser,
  message : String,
) -> ParseError {
  ParseError(
    "line " +
    self.token_line.to_string() +
    ", column " +
    self.token_column.to_string() +
    " (byte offset " +
    self.token_offset.to_string() +
    "): " +
    message,
  )
}

///|
fn DimacsParser::read_char(self : DimacsParser, expected : Char) -> Bool {
  if self.peek() is Some(actual) {
    if actual == expected {
      self.advance()
      return true
    }
    false
  } else {
    false
  }
}

///|
fn DimacsParser::read_token(self : DimacsParser) -> String raise {
  self.skip_whitespace()
  self.token_offset = self.offset
  self.token_line = self.line
  self.token_column = self.column
  let start = self.offset
  while self.peek() is Some(ch) {
    if ch.is_whitespace() {
      break
    }
    self.advance()
  }
  if self.offset == start {
    raise self.at_error("expected a token")
  }
  self.source[start:self.offset].to_owned()
}

///|
fn DimacsParser::skip_line_comment(self : DimacsParser) -> Unit {
  while self.peek() is Some(ch) {
    if ch == '\n' {
      self.advance()
      break
    }
    self.advance()
  }
}

///|
fn parse_nonnegative_int(text : String, parser : DimacsParser) -> Int32 raise {
  let mut value = 0
  for ch in text {
    let digit = ch.to_int() - '0'.to_int()
    if digit < 0 || digit > 9 {
      raise parser.at_token_error("invalid non-negative integer '" + text + "'")
    }
    if value > (2_147_483_647 - digit) / 10 {
      raise parser.at_token_error("integer '" + text + "' exceeds Int range")
    }
    value = value * 10 + digit
  }
  value
}

///|
fn DimacsParser::read_header(self : DimacsParser) -> Unit raise {
  self.skip_whitespace()
  while self.peek() is Some('c') {
    self.skip_line_comment()
    self.skip_whitespace()
  }
  if !self.read_char('p') {
    raise self.at_error("expected 'p cnf <variables> <clauses>' header")
  }
  let keyword = self.read_token()
  if keyword != "cnf" {
    raise self.at_token_error(
      "expected 'cnf' in problem header, found '" + keyword + "'",
    )
  }
  let variables_text = self.read_token()
  let clauses_text = self.read_token()
  // 声明数量只校验语法；不限制实际变量编号或实际子句数量。
  ignore(parse_nonnegative_int(variables_text, self))
  ignore(parse_nonnegative_int(clauses_text, self))
}

///|
fn DimacsParser::read_clause(self : DimacsParser) -> Clause raise {
  let literals : Array[Literal] = []
  while true {
    self.skip_whitespace()
    if self.peek() is Some('c') {
      self.skip_line_comment()
      continue
    }
    let token = self.read_token()
    let chars = token.iter()
    let mut negated = false
    let mut current = chars.next()
    if current is Some('-') {
      negated = true
      current = chars.next()
    }
    let mut value = 0
    let mut digit_count = 0
    while current is Some(ch) {
      let digit = ch.to_int() - '0'.to_int()
      if digit < 0 || digit > 9 {
        raise self.at_token_error("invalid literal '" + token + "'")
      }
      if value > (2_147_483_647 - digit) / 10 {
        raise self.at_token_error("literal '" + token + "' exceeds Int range")
      }
      value = value * 10 + digit
      digit_count += 1
      current = chars.next()
    }
    if digit_count == 0 {
      raise self.at_token_error("invalid literal '" + token + "'")
    }
    if value == 0 {
      return { literals, learnt: false, }
    }
    literals.push(literal(value, negated~))
  } nobreak {
    raise self.at_error("missing clause terminator '0'")
  }
}

///|
/// 解析 DIMACS CNF，失败时抛出带行、列和字节偏移的 `ParseError`。
/// `p cnf` 中声明的变量数和子句数仅校验格式，不限制实际内容。
pub fn parse_dimacs(input : String) -> Array[Clause] raise {
  let parser = DimacsParser::new(input)
  parser.read_header()
  let clauses : Array[Clause] = []
  while parser.peek() is Some(_) {
    parser.skip_whitespace()
    if parser.peek() is Some('c') {
      parser.skip_line_comment()
    } else if parser.peek() is Some(_) {
      clauses.push(parser.read_clause())
    }
  }
  clauses
}

///|
/// 输出规范 DIMACS CNF。变量数由所有子句的最大变量编号推导，
/// 空 CNF 输出 `p cnf 0 0`；`learnt` 不影响序列化。
pub fn format_dimacs(clauses : Array[Clause], num_variables : Int32) -> String {
  let mut actual_variables = 0
  for clause in clauses {
    for lit in clause.literals {
      if lit.variable > actual_variables {
        actual_variables = lit.variable
      }
    }
  }
  let reported_variables = if num_variables > actual_variables {
    num_variables
  } else {
    actual_variables
  }
  let output = StringBuilder()
  output.write_string(
    "p cnf " +
    reported_variables.to_string() +
    " " +
    clauses.length().to_string() +
    "\n",
  )
  for clause in clauses {
    for lit in clause.literals {
      if lit.negated {
        output.write_char('-')
      }
      output.write_string(lit.variable.to_string())
      output.write_char(' ')
    }
    output.write_string("0\n")
  }
  output.to_string()
}
