///|
test "deadline reason is absent without a deadline or before expiry" {
  assert_true(deadline_reason(None) is None)
  let future = make_deadline(milliseconds=60_000) catch {
    ParseError(message) => fail("deadline failed: \{message}")
    _ => fail("deadline failed")
  }
  assert_true(deadline_reason(Some(future)) is None)
}

///|
test "zero deadline is already expired" {
  let expired = make_deadline(milliseconds=0) catch {
    ParseError(message) => fail("deadline failed: \{message}")
    _ => fail("deadline failed")
  }
  assert_true(expired.expired())
  assert_true(
    deadline_reason(Some(expired)) is Some(reason) && reason.contains("0 ms"),
  )
}
