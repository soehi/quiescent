# 可复现演示

本文演示如何从源码构建 quiescent，运行 DIMACS 公式、数独和 N 皇后，并观察求解统计与结构化证明轨迹。命令中的 `quiescent` 指 CLI 可执行文件；不同构建目标的产物路径可能不同，请以 `moon build` 的输出为准。

## 1. 环境与构建

要求 `moonc v1.0.0-rc1`。在仓库根目录执行：

```bash
moon version --all
moon check --deny-warn
moon fmt
moon test --target native
moon test --target wasm-gc --release
moon build --target native --release
moon build --target wasm-gc --release
```

CLI 入口位于 `cmd/main`：

```bash
moon run --target native cmd/main -- solve --budget 100000 --proof examples/formula.cnf
```

如果已经生成可执行文件，也可以把 `quiescent` 替换为该文件的绝对路径。

## 2. DIMACS CNF 求解

查看输入：

```bash
cat examples/formula.cnf
```

求解并显示统计与证明轨迹：

```bash
moon run cmd/main -- solve --budget 100000 --proof examples/formula.cnf
```

从标准输入读取：

```bash
cat examples/formula.cnf | moon run cmd/main -- solve --budget 100000 --proof -
```

观察点：

- 输出应明确区分 `Sat`、`Unsat` 或 `Unknown`；
- `Statistics` 应包含 `decisions`、`propagations`、`conflicts`、`restarts`、`learnt_clauses`（累计学习数）、`deleted_clauses`（累计删除数）、`peak_learnt_clauses`（存活学习子句峰值）；
- 统计行之后应有 `c memory peak_rss_kb=N`，记录进程峰值常驻内存；
- `--proof` 输出按顺序显示 `Add(learned_clause)`，最后以 `Final` 结束；
- 不编造具体统计数字；同一工具链、输入和预算下重复运行应得到一致结果。

预算耗尽的演示：

```bash
moon run cmd/main -- solve --budget 0 --proof examples/bench/php_7_6.cnf
```

该实例的第一个非根层冲突会耗尽预算，返回 `Unknown` 并退出 `1`。`budget` 的单位是冲突次数。

墙钟上限的演示（包含输入读取与解析）：

```bash
moon run cmd/main -- solve --timeout-ms 0 --budget 1000000 examples/bench/php_7_6.cnf
```

第一个非根层冲突后检查截止时间，返回 `UNKNOWN: 墙钟截止时间 0 ms 已用完` 并退出 `1`。给足时间（例如 `--timeout-ms 60000`）时该实例仍返回 `Unsat` 并退出 `20`。截止时间按冲突数和决策数节流检查，不是硬实时保证；`--drup` 超时时输出不含最终空子句，不能当作证书使用。

### 独立检查 UNSAT 证书

在仓库根目录构建并调用发布版。Windows 使用 PowerShell 7.4 或更新版本，使原生命令的 `>` 保留原始输出字节。

```powershell
moon build --target native --release
```

```powershell
& .\_build\native\release\build\cmd\main\main.exe solve --drup examples/bench/php_7_6.cnf > _build/php_7_6.drup
```

```powershell
$LASTEXITCODE
```

```powershell
python -I scripts/check_drup.py examples/bench/php_7_6.cnf _build/php_7_6.drup
```

预期求解退出码为 `20`，检查器打印 `VERIFIED` 并退出 `0`。Linux 和 macOS 的可执行文件路径省略 `.exe`。退出 `10`、`1` 或 `2` 时，输出文件可能只包含部分推导，不可当作证书使用。检查器使用 Python 标准库，对每一步做反向单元传播，适用于验收样例。

### 机器可读输出

```bash
moon run cmd/main -- solve --json examples/formula_sat.cnf
```

stdout 只有一行 JSON，包含 `result`、SAT 时的 `model`、`stats` 和 `peak_rss_kb`；退出码仍为 `10`。UNSAT 与 Unknown 的输出分别省略 `model`、改用 `reason`。`--json` 不能和 `--proof`、`--drup` 同时使用。

## 3. 数独

```bash
moon run cmd/main -- sudoku examples/solved.sudoku
```

编码为 DIMACS 后求解：

```bash
moon run cmd/main -- encode sudoku examples/solved.sudoku > sudoku.cnf
moon run cmd/main -- solve --budget 100000 --proof sudoku.cnf
```

`examples/solved.sudoku` 是已解答谜题，用于验证解析、编码和模型输出。编码结果可用于检查变量映射与约束构造，但不同合法编码会产生不同 CNF。

## 4. N 皇后

```bash
moon run cmd/main -- queens 8
```

编码并求解：

```bash
moon run cmd/main -- encode queens 8 > queens-8.cnf
moon run cmd/main -- solve --budget 100000 --proof queens-8.cnf
```

N 皇后解不唯一；若实现按固定顺序枚举或搜索，应返回确定的一个或多个解。不要假定具体解或求解统计数字。

## 5. 最小库 API 示例

把以下代码放入使用本模块的包中，并通过 `@src` 引用公开 API：

```moonbit
///|
fn main {
  let clauses : Array[@src.Clause] = [
    @src.make_clause([@src.literal(1)]),
    @src.make_clause([@src.literal(1, negated=true)]),
  ]
  let (result, statistics, proof) =
    @src.solve(clauses, budget=100_000) |> unwrap()
  println("${result}, ${statistics}, ${proof}")
}
```

预期行为：公式 `x1 ∧ ¬x1` 在根层传播时返回 `Unsat`，统计中 `conflicts` 为 `1`、`decisions` 为 `0`，轨迹以 `Final` 结束。该行为可直接从当前库 API 验证，不依赖 CLI 是否已经生成。

## 6. 假设求解

```moonbit
///|
fn main {
  // (x1 ∨ x2)
  let clauses = [@src.make_clause([@src.literal(1), @src.literal(2)])]
  // 假设 ¬x1 与 ¬x2
  let assumptions = [
    @src.literal(1, negated=true),
    @src.literal(2, negated=true),
  ]
  let (result, _, _, core) =
    @src.solve_with_assumptions(clauses, assumptions) |> unwrap()
  println("${result}, core=${core}")
}
```

预期返回 `Unsat`，`core` 是 `assumptions` 的一个子集，且 `clauses ∧ core` 仍为 UNSAT；核心不保证最小。SAT 时模型必然满足全部假设。

## 7. 跨平台复现记录

复现实验时记录以下信息：

```text
MoonBit: moonc v1.0.0-rc1
OS: [OS]
Target: [native|wasm-gc|...]
Mode: [debug|release]
Input: [FILE]
Budget: [N]
Timeout: [N ms|none]
Peak RSS: [c memory peak_rss_kb 输出]
Result: [Sat|Unsat|Unknown]
Statistics: [实际输出]
Proof trace: [实际输出或文件路径]
```

本项目承诺同一工具链、输入和预算下的确定性搜索顺序；不承诺跨平台浮点活动的逐位一致，也不承诺大规模实例的性能数字。
