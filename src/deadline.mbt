///|
/// 墙钟截止时间。使用单调时钟计时，不受系统时间调整影响。
/// 截止时间是尽力而为的搜索上限：已经完成的结论（根层 UNSAT、SAT 模型）
/// 仍会正常返回；只有仍在搜索时才可能因超时返回 `Unknown`。
/// 与冲突预算不同，墙钟截止时间会使结果依赖机器速度，不保证可复现。
pub struct Deadline {
  start : @bench.Timestamp
  limit_us : Double
  milliseconds : Int32
}

///|
/// 创建以单调时钟计时的截止时间。负数毫秒数抛出 `ParseError`。
pub fn make_deadline(milliseconds~ : Int32) -> Deadline raise {
  if milliseconds < 0 {
    raise ParseError("墙钟截止时间必须为非负数")
  }
  {
    start: @bench.monotonic_clock_start(),
    limit_us: milliseconds.to_double() * 1000.0,
    milliseconds,
  }
}

///|
fn Deadline::expired(self : Deadline) -> Bool {
  @bench.monotonic_clock_end(self.start) >= self.limit_us
}

///|
/// 返回超时说明；未设置截止时间或尚未超时时返回 `None`。
fn deadline_reason(deadline : Deadline?) -> String? {
  match deadline {
    Some(d) =>
      if d.expired() {
        Some("墙钟截止时间 \{d.milliseconds} ms 已用完")
      } else {
        None
      }
    None => None
  }
}
