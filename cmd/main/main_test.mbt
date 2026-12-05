///|
/// `--version` 自报版本回归：CLI 的版本必须与 `moon.mod` 的 `version` 同源。
///
/// 背景：0.9.0 发布产物的 `--version` 仍输出 `quiescent 0.9.0-rc1`，因为
/// `cmd/main/main.mbt` 里硬编码了预发布候选的版本。修复后版本只来自
/// `@main.QUIESCENT_VERSION`，本文件读取仓库 `moon.mod` 并断言它与 release
/// 构建实际打印的那一行逐字相同，避免再次漂移。
///
/// 用例只读取仓库内的 `moon.mod`，不访问网络、不测量墙钟、不依赖 `_build`。

///|
/// 从测试工作目录（`moon test` 自仓库根或其上级启动）向上寻找 `moon.mod`。
fn moon_mod_source() -> String raise {
  let candidates : Array[String] = [
    "moon.mod", "../moon.mod", "../../moon.mod", "../../../moon.mod", "../../../../moon.mod",
  ]
  for candidate in candidates {
    let text = @main.read_source(Some(candidate)) catch { _ => "" }
    if text.contains("soehi/quiescent") && text.contains("version") {
      return text
    }
  }
  raise Failure(
    "moon.mod not found from the test working directory; the version regression test cannot verify the CLI version",
  )
}

///|
/// 解析 `moon.mod` 中 `version = "..."` 引号内的版本号（不依赖固定格式）。
fn moon_mod_version() -> String raise {
  let source = moon_mod_source()
  let key = "version"
  let key_index = match source.find(key) {
    Some(index) => index
    None => raise Failure("moon.mod has no version field")
  }
  let rest = source[key_index + key.length():]
  let open_index = match rest.find("\"") {
    Some(index) => index
    None => raise Failure("moon.mod version field has no quoted value")
  }
  let value = rest[open_index + 1:]
  let close_index = match value.find("\"") {
    Some(index) => index
    None => raise Failure("moon.mod version field has no closing quote")
  }
  value[:close_index].to_owned()
}

///|
test "release --version output equals moon.mod version" {
  let declared = moon_mod_version()
  assert_true(declared.length() > 0)
  // release 构建（release.yml 的 `dist/quiescent --version`）打印的就是这一行。
  assert_eq(@main.version_line(), "quiescent \{declared}\n")
  assert_eq(@main.QUIESCENT_VERSION, declared)
}

///|
test "--version, -V and version exit with code 0" {
  for argument in ["--version", "-V", "version"] {
    let code = match @main.execute([argument]) {
      Exit(code) => code
      Help => -1
    }
    assert_eq(code, 0)
  }
}
