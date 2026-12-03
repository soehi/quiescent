# quiescent 公共 API 参考

本文逐符号说明 `soehi/quiescent/src` 的公开 API。覆盖对象是 `docs/api-baseline.txt` 中的 57 个公开符号：20 个顶层函数、1 个 `suberror`、9 个 `struct`、2 个 `enum`，以及 `CnfBuilder` 的 10 个公开方法和 `Solver` 的 15 个公开方法。每个符号都有独立小节，代码块中的签名逐字取自基线；参数名、默认值与语义取自源码与测试。

版本：`0.9.0-rc1`。本文只描述既有行为，不新增 API、不改变运行时。

## 1. 使用前必须知道的契约

- 变量编号从 `1` 开始。`Literal.variable <= 0` 在归一化或构造检查时抛出 `ParseError`。
- 求解入口只接受原始子句：`Clause.learnt` 必须为 `false`；传入 `learnt=true` 会抛出 `ParseError`。
- 子句中的重复文字按首次出现顺序去重；同时含 `x` 与 `¬x` 的重言子句被静默删除。
- `Sat(model)` 是完整模型：模型覆盖 `1..max_var` 的每个变量，并能满足原始输入的全部子句。求解器在返回前内部复核（`validate_model`），失败属于内部错误并抛出 `ParseError`。
- `Unsat` 是求解结论；如需第三方可复核的证据，使用 `solve_with_drup` 或 CLI `solve --drup` 生成 DRUP 证书。`solve` 返回的 `Array[ProofStep]` 只是教学轨迹，不是可交付检查器的证书。
- `Unknown(reason)` 表示搜索因冲突预算、墙钟截止时间或学习库硬上限停止，未得出结论。`reason` 是稳定可读字符串；确定性承诺只覆盖同一预算、同一硬上限与同一输入下的字符串。
- `ParseError` 表示调用方输入问题（畸形 DIMACS、非正变量、`learnt=true`、负预算、负时限、非法数独参数等）；其他 `Failure` 表示 I/O、回调或环境错误。CLI 把两者都映射为退出码 `2`。
- `ema_alpha` 是可选确定性 EMA 活动度系数：默认 `0.0` 表示经典 VSIDS；`0 < alpha <= 1` 时按 `(1 - alpha) * activity + alpha` 更新，不读取墙钟、随机源或哈希迭代顺序。非法值（负数、大于 1、NaN）抛出 `ParseError`。假设求解与最小核心入口不接受该参数。

## 2. 结果、错误与退出码语义

### 2.1 三种结果

| 结果 | 含义 | 调用方动作 |
| --- | --- | --- |
| `Sat(model)` | 找到满足全部原始子句的完整模型 | 可再用 `satisfies` 独立复核 |
| `Unsat` | 已证明不可满足 | 需要证据时改用 `solve_with_drup` |
| `Unknown(reason)` | 冲突预算、墙钟或学习库硬上限耗尽，未得出结论 | 提高预算/时限/硬上限重试，或按失败处理 |

### 2.2 `ParseError`、`Failure` 与 `Unknown`

- `ParseError(String)` 是可捕获的公开 `suberror`。消息面向调用方，DIMACS 解析错误包含行、列与字节偏移。
- `Failure(String)` 是 MoonBit 运行时错误，用于 CLI 的 I/O、参数解析、stdout 写入失败等；库层也可能把回调抛出的错误原样传播。
- `Unknown(String)` 不是异常。当前实现会产生三类消息：
  - 冲突预算耗尽：`冲突预算 <budget> 已耗尽`；
  - 墙钟耗尽：`墙钟截止时间 <milliseconds> ms 已用完`；
  - 学习库硬上限到达：`学习库硬上限 <cap> 已到达`。仅当调用方设置 `hard_max_learnts > 0` 时可能出现；此时该冲突产生的新学习子句不被加入。
- 内部异常路径（冲突分析失败、模型复核失败等）会抛出 `ParseError`，正常输入不应触发；出现时应视为求解器缺陷而非输入问题。

### 2.3 CLI 退出码映射

| 退出码 | 触发条件 |
| --- | --- |
| `0` | 帮助、版本、`encode` 成功等非求解成功路径 |
| `1` | 求解结果为 `Unknown`（冲突预算、`--timeout-ms` 或 `--hard-max-learnts` 耗尽） |
| `2` | 参数、输入、DIMACS 解析、I/O 或其他错误（`ParseError` / `Failure`） |
| `10` | 求解结果为 `Sat` |
| `20` | 求解结果为 `Unsat` |

`solve` 的 `--proof` 与 `--json` 不改变退出码；`--drup` 也保持 `10/20/1`。只有退出码 `20` 时，DRUP 输出才可能是完整证书。

### 2.4 SAT 模型复核

求解器在返回 `Sat(model)` 前会核对：模型覆盖全部子句变量；每条原始子句至少有一个文字与模型一致。公开函数 `satisfies(clauses, model)` 用于调用方侧复核，但它不强制模型完整：未赋值变量按 `-1` 处理，含未赋值正文字的子句判为未满足，含未赋值负文字的子句会被当作满足。因此调用方应只传完整模型；变量编号非正或同一变量出现矛盾取值时 `satisfies` 返回 `false`。实现细节见源码 `src/model.mbt`。

### 2.5 UNSAT 证书

`solve_with_drup` 把新增学习子句、删除子句和最终空子句逐行写到回调。仅当返回 `Unsat` 时，输出才是完整 DRUP 证书，最后一行为 `0\n`。`Sat` 与 `Unknown` 可能留下中间行，不能作为 UNSAT 证据。`solve_with_assumptions` / `solve_with_minimal_core` 的结论相对于假设集合，不是原始 CNF 的证书；`Solver::solve_with_proof` 返回 `ProofStep` 轨迹，也不是流式证书。

### 2.6 预算与墙钟

- `budget`（默认 `100_000`）按冲突次数计量，是确定性上限；`stats.conflicts > budget` 时返回 `Unknown`。`budget = 0` 时跳过预处理并禁止冲突搜索；根层即可判定的公式仍可能直接返回 `Sat` / `Unsat`。
- `deadline` 使用单调时钟，单位毫秒，结果依赖机器速度。检查是尽力而为的：冲突路径每约 256 次、决策路径每约 4096 次、预处理每约 1024 个工作单元检查一次。已经完成的根层 UNSAT 或 SAT 模型仍会返回。
- `hard_max_learnts`（默认 `0`）是学习库硬上限。`0` 关闭；正数表示存活学习子句（含锁定子句、单元与二值子句）的上限。加入新学习子句前若已达上限，先按现有策略精简；精简后仍达到上限则返回 `Unknown("学习库硬上限 <cap> 已到达")`，且不加入该子句。它独立于软目标 `max_learnts`，默认路径的统计、DRUP 输出与增量状态逐字节不变。
- `solve_with_deadline` 从函数进入时开始计时；需要覆盖输入读取与解析时，先构造 `make_deadline`，再把 `deadline~` 传给各求解入口（CLI `--timeout-ms` 即采用后者）。

## 3. 顶层函数

### `encode_n_queens`

**用途**：把 N 皇后谜题编码为 CNF。

**签名**：

```moonbit
pub fn encode_n_queens(NQueens) -> (Array[Clause], Int32)
```

**参数**：`NQueens` 由 `n_queens(size)` 构造；`size` 为棋盘边长。

**返回值**：`(clauses, num_variables)`。`size >= 4` 时变量数为 `size * size`，编码“每行恰好一个、每列恰好一个、每条对角线至多一个”。`size < 4` 时返回 `([空子句], 0)`，即一个显式 UNSAT 编码。

**错误/Unknown 语义**：不抛异常；`size < 4` 用空子句表达不可满足，而不是报错。

**最小示例**：

```moonbit
let (clauses, n) = @src.encode_n_queens(@src.n_queens(4))
println("vars=\{n} clauses=\{clauses.length()}")
```

### `encode_sudoku`

**用途**：把标准 9×9 数独编码为 CNF。

**签名**：

```moonbit
pub fn encode_sudoku(Sudoku) -> (Array[Clause], Int32) raise
```

**参数**：`Sudoku` 的 `size` 必须为 `9`，`givens` 长度必须为 `81`，按行优先排列，`0` 表示空格，取值 `0..9`。

**返回值**：`(clauses, 729)`。变量编号为 `x(row, col, value) = (row * 9 + col) * 9 + value`；编码每个单元格恰有一个数字，每行、每列、每宫恰有 `1..9` 各一次。每个给定值追加一条单元子句。

**错误/Unknown 语义**：`size != 9`、`givens` 长度不是 `81`、或任一给定值不在 `0..9` 时抛出 `ParseError`。互相冲突的给定值不抛异常，而是追加空子句，使公式为 UNSAT。

**最小示例**：

```moonbit
let givens = Array::make(81, 0)
let (clauses, n) = @src.encode_sudoku(@src.sudoku(9, givens))
let (result, _, _) = @src.solve(clauses, max_learnts=20_000)
```

### `format_dimacs`

**用途**：把子句序列化为规范 DIMACS CNF 文本。

**签名**：

```moonbit
pub fn format_dimacs(Array[Clause], Int32) -> String
```

**参数**：子句数组；`num_variables` 是希望声明的变量数。实际报告值取 `max(num_variables, 子句中最大变量编号)`，头中的子句数固定为 `clauses.length()`。空 CNF 时子句数为 `0`：`num_variables = 0` 输出 `p cnf 0 0`，`num_variables > 0` 输出 `p cnf <num_variables> 0`。

**返回值**：以 `\n` 结尾的 DIMACS 文本。每行子句以 `0` 结束；`learnt` 标记不影响输出。负文字写作 `-<var>`。

**错误/Unknown 语义**：不抛异常。此函数不做输入合法性检查；非正变量会按原值写出。

**最小示例**：

```moonbit
let text = @src.format_dimacs(
  [@src.make_clause([@src.literal(1), @src.literal(2, negated=true)])],
  2,
)
println(text) // p cnf 2 1\n1 -2 0\n
```

### `literal`

**用途**：构造一个 `Literal`。

**签名**：

```moonbit
pub fn literal(Int32, negated? : Bool) -> Literal
```

**参数**：变量编号；可选 `negated`，默认 `false`。

**返回值**：`{ variable, negated }`。本函数不校验变量编号是否为正；非法编号会在求解入口归一化时抛出 `ParseError`。

**错误/Unknown 语义**：不抛异常。

**最小示例**：

```moonbit
let pos = @src.literal(3)
let neg = @src.literal(3, negated=true)
```

### `make_clause`

**用途**：构造普通原始子句。

**签名**：

```moonbit
pub fn make_clause(Array[Literal]) -> Clause
```

**参数**：文字数组；数组按引用保存，不复制。

**返回值**：`{ literals, learnt: false }`。

**错误/Unknown 语义**：不抛异常；文字合法性在求解或预处理时检查。

**最小示例**：

```moonbit
let clause = @src.make_clause([@src.literal(1), @src.literal(2)])
```

### `make_deadline`

**用途**：创建墙钟截止时间。

**签名**：

```moonbit
pub fn make_deadline(milliseconds~ : Int32) -> Deadline raise
```

**参数**：`milliseconds` 为从调用时刻起的毫秒预算，必须非负。

**返回值**：`Deadline`，内部记录单调时钟起点、微秒上限与原始毫秒数。

**错误/Unknown 语义**：负毫秒数抛出 `ParseError("墙钟截止时间必须为非负数")`。截止时间只影响仍在搜索的求解：已完成结论仍会返回。

**最小示例**：

```moonbit
let deadline = @src.make_deadline(milliseconds=50)
let (result, stats) = @src.solve_without_proof(clauses, deadline=Some(deadline))
```

### `make_learnt_clause`

**用途**：构造带 `learnt=true` 标记的子句。

**签名**：

```moonbit
pub fn make_learnt_clause(Array[Literal]) -> Clause
```

**参数**：文字数组；数组按引用保存。

**返回值**：`{ literals, learnt: true }`。该标记用于验证输入契约：求解与预处理入口会拒绝这种子句。

**错误/Unknown 语义**：构造本身不抛异常；把它传给 `solve` / `preprocess` / `Solver::add_clause` 会得到 `ParseError`。

**最小示例**：

```moonbit
let learnt = @src.make_learnt_clause([@src.literal(1)])
// @src.solve([learnt]) 会抛出 ParseError
```

### `minimize_assumptions`

**用途**：收缩一组已知 UNSAT 的假设，得到更小的冲突集合。

**签名**：

```moonbit
pub fn minimize_assumptions(Array[Clause], Array[Literal], budget? : Int32, deadline? : Deadline?) -> (Array[Literal], Statistics) raise
```

**参数**：原始子句；`core` 是使公式 UNSAT 的假设集合（调用方保证）；`budget` 默认 `100_000`，每次内部检查单独使用；`deadline` 由所有内部检查共享。

**返回值**：`(minimal, stats)`。`minimal` 是收缩后的子集；`stats` 是全部检查求解的累计统计。内部求解返回 `Unknown` 时视为“不能删除”，因此结果仍保持 UNSAT。

**错误/Unknown 语义**：不重新验证 `core` 是否真的 UNSAT；预算为负、子句非法或假设变量非正会抛出 `ParseError`。`core.length() <= 1` 时直接原样返回，不启动任何求解，也不校验预算与假设。实现细节见源码 `src/types.mbt`。

**最小示例**：

```moonbit
let (minimal, stats) = @src.minimize_assumptions(
  clauses,
  [@src.literal(1), @src.literal(2)],
  budget=50_000,
)
```

### `n_queens`

**用途**：构造 `NQueens` 谜题描述。

**签名**：

```moonbit
pub fn n_queens(Int32) -> NQueens
```

**参数**：棋盘边长；不校验，负数会在编码时走 `size < 4` 的 UNSAT 分支。

**返回值**：`{ size }`。

**错误/Unknown 语义**：不抛异常。

**最小示例**：

```moonbit
let puzzle = @src.n_queens(8)
```

### `new_solver`

**用途**：创建增量求解器的顶层便捷入口。

**签名**：

```moonbit
pub fn new_solver(max_learnts? : Int32) -> Solver
```

**参数**：`max_learnts` 是学习子句精简目标，默认 `20_000`；负值取消限制。

**返回值**：与 `Solver::new(max_learnts~)` 完全相同的新 `Solver`。

**错误/Unknown 语义**：不抛异常。

**最小示例**：

```moonbit
let solver = @src.new_solver(max_learnts=5_000)
```

### `parse_dimacs`

**用途**：解析 DIMACS CNF。

**签名**：

```moonbit
pub fn parse_dimacs(String) -> Array[Clause] raise
```

**参数**：完整 DIMACS 文本。必须有 `p cnf <variables> <clauses>` 头；`c` 开头的行是注释。

**返回值**：原始子句数组（全部 `learnt=false`）。头中的变量数与子句数只做语法校验，不限制实际变量编号或实际子句数。

**错误/Unknown 语义**：缺头、`cnf` 关键字错误、非法文字、整数溢出、缺少子句结束符 `0` 等抛出 `ParseError`，消息含行、列与字节偏移；不返回部分公式。

**最小示例**：

```moonbit
let clauses = @src.parse_dimacs("p cnf 2 1\n1 -2 0\n")
```

### `preprocess`

**用途**：对 CNF 做公开的基础预处理。

**签名**：

```moonbit
pub fn preprocess(Array[Clause], allow_pure_literal? : Bool) -> PreprocessResult raise
```

**参数**：原始子句；`allow_pure_literal` 默认 `false`。启用后额外做纯文字消除，但该赋值只保持可满足性，不是逻辑蕴含，会破坏 UNSAT 证书。

**返回值**：`PreprocessResult`，包含化简后子句、根层赋值、UNSAT 标记与移除计数。根层单元传播保持逻辑等价；赋值必须回填到最终 SAT 模型。输出顺序跟随输入顺序。

**错误/Unknown 语义**：`learnt=true` 或变量编号非正抛出 `ParseError`。矛盾通过 `unsat=true` 报告，而不是异常。本函数不接收 `Deadline`；`removed_clauses` 与 `removed_literals` 是输入与输出的计数差。

**最小示例**：

```moonbit
let pre = @src.preprocess([@src.make_clause([@src.literal(1)])])
if pre.unsat {
  println("UNSAT by unit propagation")
}
```

### `satisfies`

**用途**：独立检查模型是否满足全部子句；调用方应传入覆盖全部相关变量的完整模型。

**签名**：

```moonbit
pub fn satisfies(Array[Clause], Array[Literal]) -> Bool
```

**参数**：子句；模型文字按 DIMACS 语义解释（正文字为真，负文字为假）。

**返回值**：`true` 当且仅当每条子句至少一个文字为真，且模型内部无矛盾。模型为每个相关变量给出取值时语义与 DIMACS 一致。按当前实现，未赋值变量按 `-1` 处理：含未赋值正文字的子句不被满足，含未赋值负文字的子句会被当作满足；因此本函数不能单独证明模型完整。同一变量矛盾取值返回 `false`；模型中变量编号非正返回 `false`。实现细节见源码 `src/model.mbt`。

**错误/Unknown 语义**：非法模型（模型文字 `variable <= 0`）返回 `false`。子句必须使用合法 DIMACS 变量（`variable >= 1`）；若子句文字 `variable <= 0`，`src/model.mbt` 会以 `values[lit.variable - 1]` 越界访问，行为未定义，可能中止进程（实现细节见源码 `src/model.mbt`）。调用方应先用 `parse_dimacs` 解析或自行校验子句，不要把非法子句当作会安全返回 `false` 的输入。

**最小示例**：

```moonbit
let ok = @src.satisfies(
  [@src.make_clause([@src.literal(1), @src.literal(2)])],
  [@src.literal(1)],
)
```

### `solve`

**用途**：一次性求解，返回结论、统计与教学轨迹。

**签名**：

```moonbit
pub fn solve(Array[Clause], budget? : Int32, deadline? : Deadline?, max_learnts? : Int32, ema_alpha? : Double, hard_max_learnts? : Int32, inprocessing? : Bool) -> (SolveResult, Statistics, Array[ProofStep]) raise
```

**参数**：原始子句；`budget` 默认 `100_000`；`deadline` 默认 `None`；`max_learnts` 默认 `20_000`；`ema_alpha` 默认 `0.0`（经典 VSIDS），`0 < ema_alpha <= 1` 时启用确定性 EMA 活动度；`hard_max_learnts` 默认 `0`（关闭），正数为存活学习子句硬上限；`inprocessing` 默认 `false`，启用搜索期 proof-safe 学习子句化简（重复文字去重、删除重言式与根层满足且未锁定的学习子句）。默认 `false` 时结论、统计与证明输出不变。

**返回值**：`(result, stats, proof)`。`proof` 在 UNSAT 时以 `Final` 结束，并包含求解过程中学到的子句（`Add`）；它不是可交付 DRUP 检查器的证书。硬上限触发 `Unknown` 时不产生 `Final`。

**错误/Unknown 语义**：`learnt=true`、变量非正、预算为负、`hard_max_learnts` 为负、`ema_alpha` 非法（负数、大于 1、NaN）抛出 `ParseError`。冲突预算耗尽返回 `Unknown("冲突预算 N 已耗尽")`；墙钟耗尽返回 `Unknown("墙钟截止时间 N ms 已用完")`；已达硬上限且精简后仍无法降到上限以下返回 `Unknown("学习库硬上限 N 已到达")`，且该次冲突的新学习子句不加入。返回 `Sat` 前内部复核模型。实现细节见源码 `src/solver.mbt`。

**最小示例**：

```moonbit
let clauses = @src.parse_dimacs("p cnf 1 1\n1 0\n")
let (result, stats, proof) = @src.solve(clauses, budget=10_000)
match result {
  @src.Sat(model) => println("SAT \{model.length()}")
  @src.Unsat => println("UNSAT after \{stats.conflicts} conflicts")
  @src.Unknown(reason) => println("UNKNOWN: \{reason}")
}
```

### `solve_with_assumptions`

**用途**：在给定假设下求解，并返回冲突假设子集。

**签名**：

```moonbit
pub fn solve_with_assumptions(Array[Clause], Array[Literal], budget? : Int32, deadline? : Deadline?, max_learnts? : Int32, inprocessing? : Bool) -> (SolveResult, Statistics, Array[ProofStep], Array[Literal]) raise
```

**参数**：原始子句；`assumptions` 按给定顺序作为决策文字压入连续决策层；`budget` 默认 `100_000`；`deadline` 默认 `None`；`max_learnts` 默认 `20_000`；`inprocessing` 默认 `false`，语义与 `solve` 相同，只影响搜索期学习库清理，不改变假设核心语义。

**返回值**：`(result, stats, proof, core)`。UNSAT 时 `core` 是导致冲突的假设子集，**不保证最小**；空集表示原公式本身 UNSAT。`Sat` 时模型满足全部假设；`Sat` / `Unknown` 时 `core` 为空数组。

**错误/Unknown 语义**：假设变量非正、原始子句非法、预算为负抛出 `ParseError`；若预处理阶段已判定原公式 UNSAT，函数可能先返回 `Unsat` 而不再检查假设（实现细节见源码）。预算或墙钟耗尽返回 `Unknown`，此时 `core` 为空。假设求解的轨迹不是原始 CNF 的 UNSAT 证书。

**最小示例**：

```moonbit
let (result, stats, _, core) = @src.solve_with_assumptions(
  clauses,
  [@src.literal(1), @src.literal(2, negated=true)],
)
if result is @src.Unsat {
  println("conflicting assumptions: \{core.length()}")
}
```

### `solve_with_deadline`

**用途**：以毫秒数创建墙钟截止时间并求解的便捷入口。

**签名**：

```moonbit
pub fn solve_with_deadline(Array[Clause], deadline_ms~ : Int32, budget? : Int32, max_learnts? : Int32) -> (SolveResult, Statistics) raise
```

**参数**：原始子句；`deadline_ms` 从进入本函数时开始计时，不包含调用方读取和解析输入的时间；`budget` 默认 `100_000`；`max_learnts` 默认 `20_000`。本入口不接受 EMA 系数，需要 EMA 时用 `solve` 并自行传 `deadline`。

**返回值**：`(result, stats)`，不返回证明轨迹，也不接受假设。

**错误/Unknown 语义**：负 `deadline_ms` 由 `make_deadline` 抛出 `ParseError`；其余输入错误同上。超时返回 `Unknown`。需要覆盖解析时间时改用 `make_deadline` + 各入口的 `deadline~`。

**最小示例**：

```moonbit
let (result, stats) = @src.solve_with_deadline(clauses, deadline_ms=100)
```

### `solve_with_drup`

**用途**：求解并逐行输出 DRUP 证书。

**签名**：

```moonbit
pub fn solve_with_drup(Array[Clause], emit~ : (String) -> Unit raise, budget? : Int32, deadline? : Deadline?, max_learnts? : Int32, ema_alpha? : Double, hard_max_learnts? : Int32, inprocessing? : Bool) -> (SolveResult, Statistics) raise
```

**参数**：原始子句；`emit` 接收每条 DRUP 行（新增子句、`d ` 删除行、最终 `0\n`）；`budget` 默认 `100_000`；`deadline` 默认 `None`；`max_learnts` 默认 `20_000`；`ema_alpha` 默认 `0.0`（经典 VSIDS），`0 < ema_alpha <= 1` 时启用确定性 EMA 活动度，CLI 的 `--ema --drup` 会把它传给本入口；`hard_max_learnts` 默认 `0`（关闭），正数为硬上限；`inprocessing` 默认 `false`，启用后按与 `reduce_learnts` 相同口径输出学习子句删除行，不新增 RAT/DRAT-UP 步骤，因此 `--inprocessing --drup` 的证书仍可被 RUP 检查器验证。

**返回值**：`(result, stats)`。仅 `Unsat` 的输出是完整证书；`Sat` / `Unknown` 可能留下不完整中间行，不得作为 UNSAT 证据。证书应使用原始输入子句检查。

**错误/Unknown 语义**：`emit` 抛出的错误会中止求解并原样传给调用方；`hard_max_learnts` 为负、`ema_alpha` 非法（负数、大于 1、NaN）或其余输入错误抛出 `ParseError`。超时/预算耗尽或硬上限触发返回 `Unknown`，且不会输出最终空子句；硬上限路径可能先输出精简删除行。

**最小示例**：

```moonbit
let lines = StringBuilder()
let (result, stats) = @src.solve_with_drup(
  clauses,
  emit=fn(line) { lines.write_string(line) },
)
// 只有 result is Unsat 时 lines 才是完整证书
```

### `solve_with_minimal_core`

**用途**：假设求解，并在 UNSAT 时把核心收缩到极小。

**签名**：

```moonbit
pub fn solve_with_minimal_core(Array[Clause], Array[Literal], budget? : Int32, deadline? : Deadline?) -> (SolveResult, Statistics, Array[ProofStep], Array[Literal]) raise
```

**参数**：原始子句；`assumptions`；`budget` 默认 `100_000`，首次求解与每次收缩检查分别使用；`deadline` 由首次求解和全部收缩检查共享。

**返回值**：`(result, stats, proof, core)`。UNSAT 时对首次核心逐项删除并复验，得到“删除任一假设都会变为可满足”的极小核心；`stats` 是首次求解与所有收缩检查的累计值；`proof` 只来自首次求解，不包含收缩检查的轨迹。SAT / Unknown 时 `core` 为空数组。

**错误/Unknown 语义**：输入错误同 `solve_with_assumptions`。收缩过程中的 `Unknown` 视为“不能删除”，因此最终核心仍保持 UNSAT，但可能不是极小。最小性只在预算/时限允许的检查范围内成立。

**最小示例**：

```moonbit
let (result, stats, _, core) = @src.solve_with_minimal_core(
  clauses,
  [@src.literal(1), @src.literal(2)],
  budget=200_000,
)
```

### `solve_without_proof`

**用途**：一次性求解，不生成证明轨迹；可选有界预处理。

**签名**：

```moonbit
pub fn solve_without_proof(Array[Clause], budget? : Int32, deadline? : Deadline?, max_learnts? : Int32, bounded_preprocess? : Bool, ema_alpha? : Double, hard_max_learnts? : Int32, inprocessing? : Bool) -> (SolveResult, Statistics) raise
```

**参数**：原始子句；`budget` 默认 `100_000`；`deadline` 默认 `None`；`max_learnts` 默认 `20_000`；`bounded_preprocess` 默认 `false`。为 `true` 且 `budget > 0` 时追加有界 SSR/BVE，并在 SAT 时重建模型；`ema_alpha` 默认 `0.0`，启用规则同 `solve`，并贯穿有界预处理后的搜索；`hard_max_learnts` 默认 `0`（关闭），正数为硬上限，同样贯穿两条路径；`inprocessing` 默认 `false`，贯穿无证明搜索与有界预处理后的搜索。

**返回值**：`(result, stats)`。默认路径仍执行 proof-safe 根层单元传播；`bounded_preprocess=true` 只适用于无假设、无证书的一次性求解。

**错误/Unknown 语义**：输入错误或 `hard_max_learnts` 为负抛出 `ParseError`；预算/墙钟耗尽或学习库硬上限触发返回 `Unknown`。`budget < 0` 时 `bounded_preprocess` 分支不会执行（该分支要求 `budget > 0`），函数直接进入无证明求解路径并先抛出 `ParseError`。`budget > 0` 且启用有界预处理时，预处理若已得出 `Sat` / `Unsat` 会提前返回；有界预处理超时通过 `Unknown` 返回，统计可能只覆盖已完成的阶段。实现细节见源码 `src/solver.mbt`。

**最小示例**：

```moonbit
let (result, stats) = @src.solve_without_proof(
  clauses,
  budget=100_000,
  bounded_preprocess=true,
)
```

### `sudoku`

**用途**：构造 `Sudoku` 谜题描述。

**签名**：

```moonbit
pub fn sudoku(Int32, Array[Int32]) -> Sudoku
```

**参数**：`size` 与按行优先排列的 `givens`（`0` 表示空格）。构造器不校验；校验发生在 `encode_sudoku`。

**返回值**：`{ size, givens }`。

**错误/Unknown 语义**：不抛异常。

**最小示例**：

```moonbit
let puzzle = @src.sudoku(9, Array::make(81, 0))
```

## 4. 错误类型

### `ParseError`

**用途**：公开的输入/参数错误类型。

**签名**：

```moonbit
#derive(@debug.Debug)
pub suberror ParseError {
  ParseError(String)
}
```

**参数**：构造子携带面向调用方的错误消息。

**返回值**：作为 `raise` 的控制流；可用 `catch { @src.ParseError(message) => ... }` 捕获。

**错误/Unknown 语义**：典型触发点：DIMACS 语法错误、`learnt=true` 输入、变量编号非正、预算为负、负截止时间、非法数独参数、假设变量非法。CLI 捕获后写 stderr 并以退出码 `2` 结束。

**最小示例**：

```moonbit
try {
  let _ = @src.parse_dimacs("not dimacs")
} catch {
  @src.ParseError(message) => println("bad input: \{message}")
  error => println("other: \{error}")
}
```

## 5. 数据类型与公开方法

### `Clause`

**用途**：CNF 子句。

**签名**：

```moonbit
#derive(Eq, @debug.Debug)
pub struct Clause {
  literals : Array[Literal]
  learnt : Bool
}
```

**参数/字段**：`literals` 是文字数组；`learnt` 标记是否为学习子句。公共求解入口只接受 `learnt=false`。

**返回值**：结构体值；`Eq` 与 `Debug` 可用于测试和诊断。

**错误/Unknown 语义**：字段本身不做校验。重言式与重复文字在求解归一化时处理；非法变量编号会抛出 `ParseError`。

**最小示例**：

```moonbit
let clause = { literals: [@src.literal(1)], learnt: false }
```

### `CnfBuilder`

**用途**：顺序分配变量、收集子句的 CNF 编码器。

**签名**：

```moonbit
pub struct CnfBuilder {
  mut num_variables : Int32
  clauses : Array[Clause]
}
```

**参数/字段**：`num_variables` 是已分配变量数（从 `0` 开始递增）；`clauses` 是按添加顺序保存的子句。

**返回值**：结构体值，通过方法修改。

**错误/Unknown 语义**：不抛异常；方法不做文字合法性校验。

**最小示例**：

```moonbit
let builder = @src.CnfBuilder::new()
let x = builder.new_variable()
builder.add([@src.literal(x)])
let (clauses, n) = builder.build()
```

### `CnfBuilder::add`

**用途**：向构建器添加一条原始子句。

**签名**：

```moonbit
pub fn CnfBuilder::add(Self, Array[Literal]) -> Unit
```

**参数**：文字数组；数组会被复制，`learnt` 置为 `false`。

**返回值**：`Unit`。

**错误/Unknown 语义**：不抛异常。

**最小示例**：

```moonbit
builder.add([@src.literal(1), @src.literal(2)])
```

### `CnfBuilder::add_clause`

**用途**：`add` 的别名。

**签名**：

```moonbit
pub fn CnfBuilder::add_clause(Self, Array[Literal]) -> Unit
```

**参数**：文字数组；复制后添加。

**返回值**：`Unit`。

**错误/Unknown 语义**：不抛异常。

**最小示例**：

```moonbit
builder.add_clause([@src.literal(1)])
```

### `CnfBuilder::at_least_one`

**用途**：添加“至少一个文字为真”的约束。

**签名**：

```moonbit
pub fn CnfBuilder::at_least_one(Self, Array[Literal]) -> Unit
```

**参数**：文字数组；空数组会添加一个空子句（即 UNSAT）。

**返回值**：`Unit`。

**错误/Unknown 语义**：不抛异常。

**最小示例**：

```moonbit
builder.at_least_one([@src.literal(1), @src.literal(2)])
```

### `CnfBuilder::at_most_one`

**用途**：添加“至多一个文字为真”的约束。

**签名**：

```moonbit
pub fn CnfBuilder::at_most_one(Self, Array[Literal]) -> Unit
```

**参数**：文字数组；实现为所有下标对 `(i, j)` 的二元子句 `(¬li ∨ ¬lj)`。

**返回值**：`Unit`。

**错误/Unknown 语义**：不抛异常；空数组或单元素数组不添加任何子句。

**最小示例**：

```moonbit
builder.at_most_one([@src.literal(1), @src.literal(2)])
```

### `CnfBuilder::build`

**用途**：导出子句与变量数。

**签名**：

```moonbit
pub fn CnfBuilder::build(Self) -> (Array[Clause], Int32)
```

**参数**：无。

**返回值**：`(clauses, num_variables)`；子句数组是深拷贝，之后修改构建器不会影响返回值。

**错误/Unknown 语义**：不抛异常。

**最小示例**：

```moonbit
let (clauses, n) = builder.build()
```

### `CnfBuilder::exactly_one`

**用途**：添加“恰好一个文字为真”的约束。

**签名**：

```moonbit
pub fn CnfBuilder::exactly_one(Self, Array[Literal]) -> Unit
```

**参数**：文字数组；等价于依次调用 `at_least_one` 与 `at_most_one`。

**返回值**：`Unit`。

**错误/Unknown 语义**：不抛异常；空数组会产生空子句。

**最小示例**：

```moonbit
builder.exactly_one([@src.literal(1), @src.literal(2)])
```

### `CnfBuilder::iff`

**用途**：添加两个文字的等价约束。

**签名**：

```moonbit
pub fn CnfBuilder::iff(Self, Literal, Literal) -> Unit
```

**参数**：两个文字 `a`、`b`；添加 `(¬a ∨ b) ∧ (¬b ∨ a)`。

**返回值**：`Unit`。

**错误/Unknown 语义**：不抛异常。

**最小示例**：

```moonbit
builder.iff(@src.literal(1), @src.literal(2))
```

### `CnfBuilder::imply`

**用途**：添加蕴含约束。

**签名**：

```moonbit
pub fn CnfBuilder::imply(Self, Literal, Literal) -> Unit
```

**参数**：`a`、`b`；添加 `¬a ∨ b`。

**返回值**：`Unit`。

**错误/Unknown 语义**：不抛异常。

**最小示例**：

```moonbit
builder.imply(@src.literal(1), @src.literal(2))
```

### `CnfBuilder::new`

**用途**：创建空构建器。

**签名**：

```moonbit
pub fn CnfBuilder::new() -> Self
```

**参数**：无。

**返回值**：`num_variables = 0`、`clauses = []` 的新构建器。

**错误/Unknown 语义**：不抛异常。

**最小示例**：

```moonbit
let builder = @src.CnfBuilder::new()
```

### `CnfBuilder::new_variable`

**用途**：分配一个新变量并返回编号。

**签名**：

```moonbit
pub fn CnfBuilder::new_variable(Self) -> Int32
```

**参数**：无。

**返回值**：自增后的变量编号，从 `1` 开始。

**错误/Unknown 语义**：不抛异常；编号单调递增。

**最小示例**：

```moonbit
let x = builder.new_variable()
```

### `Deadline`

**用途**：墙钟截止时间值。

**签名**：

```moonbit
pub struct Deadline {
  start : @bench.Timestamp
  limit_us : Double
  milliseconds : Int32
}
```

**参数/字段**：`start` 是单调时钟起点（`@bench.Timestamp`）；`limit_us` 是以微秒计的预算；`milliseconds` 是构造时的原始毫秒数，用于生成超时消息。

**返回值**：结构体值；应通过 `make_deadline` 创建。

**错误/Unknown 语义**：结构体本身不抛异常；手工构造字段可能得到无意义的时间基准。截止时间是尽力而为上限，不保证硬实时。

**最小示例**：

```moonbit
let deadline = @src.make_deadline(milliseconds=100)
let ms = deadline.milliseconds
```

### `Literal`

**用途**：带极性的变量文字。

**签名**：

```moonbit
#derive(Eq, @debug.Debug)
pub struct Literal {
  variable : Int32
  negated : Bool
}
```

**参数/字段**：`variable` 为变量编号（合法值从 `1` 开始）；`negated` 为真表示该文字是变量取反。

**返回值**：结构体值；建议用 `literal` 构造。

**错误/Unknown 语义**：不校验编号；非法编号在求解/预处理归一化时抛出 `ParseError`。

**最小示例**：

```moonbit
let lit = { variable: 1, negated: false }
```

### `NQueens`

**用途**：N 皇后谜题描述。

**签名**：

```moonbit
#derive(Eq, @debug.Debug)
pub struct NQueens {
  size : Int32
}
```

**参数/字段**：`size` 为棋盘边长。

**返回值**：结构体值；用 `n_queens` 构造。

**错误/Unknown 语义**：不抛异常；`size < 4` 在编码时产生显式 UNSAT。

**最小示例**：

```moonbit
let puzzle = @src.n_queens(4)
let n = puzzle.size
```

### `PreprocessResult`

**用途**：公开基础预处理的结果。

**签名**：

```moonbit
pub struct PreprocessResult {
  clauses : Array[Clause]
  assignments : Array[Literal]
  unsat : Bool
  removed_clauses : Int32
  removed_literals : Int32
}
```

**参数/字段**：`clauses` 是化简后的子句；`assignments` 是根层确定的赋值，需要回填最终模型；`unsat` 表示单元传播或空子句已导出矛盾；`removed_clauses` 是输入子句数减输出子句数（含重言式丢弃）；`removed_literals` 是输入文字出现次数减输出文字出现次数（含去重、重言、被满足子句和单元子句消费）。

**返回值**：由 `preprocess` 返回。

**错误/Unknown 语义**：矛盾通过 `unsat=true` 表达，不抛异常；输入非法由 `preprocess` 抛出 `ParseError`。

**最小示例**：

```moonbit
let pre = @src.preprocess(clauses)
let remaining = pre.clauses.length()
```

### `ProofStep`

**用途**：教学轨迹中的一步。

**签名**：

```moonbit
#derive(Eq, @debug.Debug)
pub enum ProofStep {
  Add(Array[Literal])
  Final
}
```

**参数/变体**：`Add(literals)` 表示学到一条子句；`Final` 表示已导出 UNSAT。SAT 或 Unknown 的轨迹没有 `Final`。

**返回值**：由 `solve`、`solve_with_assumptions`、`solve_with_minimal_core`、`Solver::solve_with_proof` 返回。

**错误/Unknown 语义**：轨迹不是 DRUP/DRAT 证书；不要把它交给证书检查器。`Add` 数组按值保存副本。

**最小示例**：

```moonbit
let (result, stats, proof) = @src.solve(clauses)
for step in proof {
  match step {
    @src.Add(literals) => println("learned \{literals.length()} literals")
    @src.Final => println("UNSAT reached")
  }
}
```

### `SolveResult`

**用途**：求解结论。

**签名**：

```moonbit
#derive(Eq, @debug.Debug)
pub enum SolveResult {
  Sat(Array[Literal])
  Unsat
  Unknown(String)
}
```

**参数/变体**：`Sat(model)` 携带完整模型；`Unsat` 表示已证明不可满足；`Unknown(reason)` 携带预算/墙钟耗尽原因。

**返回值**：所有公开求解入口的结果。

**错误/Unknown 语义**：`Unknown` 不是异常；调用方应检查字符串并按重试或失败处理。`Sat` 模型已由求解器内部复核。

**最小示例**：

```moonbit
match result {
  @src.Sat(model) => println("sat: \{model.length()}")
  @src.Unsat => println("unsat")
  @src.Unknown(reason) => println("unknown: \{reason}")
}
```

### `Solver`

**用途**：增量求解器，跨调用保留根层传播、watch 表、学习子句、VSIDS 或可选确定性 EMA 活动度与相位；可选学习库硬上限。

**签名**：

```moonbit
pub struct Solver {
  // private fields
}
```

**参数/字段**：无公开字段；通过 `new` / `new_solver` 创建，通过方法追加子句、求解和重置。

**返回值**：结构体值。

**错误/Unknown 语义**：追加非法子句抛出 `ParseError`；内部搜索出错时学习库会被清空以避免部分更新的 watch 表；原公式根层 UNSAT 后 `solve` 直接返回 `Unsat` 且统计为零，直到 `reset`。

**最小示例**：

```moonbit
let solver = @src.Solver::new(max_learnts=20_000)
solver.add_literals([@src.literal(1)])
let (result, stats, core) = solver.solve(budget=10_000)
```

### `Solver::add_clause`

**用途**：向增量求解器追加一条原始子句。

**签名**：

```moonbit
pub fn Solver::add_clause(Self, Clause) -> Unit raise
```

**参数**：`Clause`；必须 `learnt=false`，所有变量编号必须为正。数组会被复制。

**返回值**：`Unit`。子句在下次求解时安装并传播；重言式与重复文字留给归一化处理。

**错误/Unknown 语义**：`learnt=true` 或变量非正抛出 `ParseError`。

**最小示例**：

```moonbit
solver.add_clause(@src.make_clause([@src.literal(1), @src.literal(2)]))
```

### `Solver::add_literals`

**用途**：以文字数组追加原始子句的便捷入口。

**签名**：

```moonbit
pub fn Solver::add_literals(Self, Array[Literal]) -> Unit raise
```

**参数**：文字数组；等价于 `add_clause(make_clause(literals))`。

**返回值**：`Unit`。

**错误/Unknown 语义**：变量编号非正抛出 `ParseError`。

**最小示例**：

```moonbit
solver.add_literals([@src.literal(1, negated=true)])
```

### `Solver::clause_count`

**用途**：查询已追加的原始子句数量。

**签名**：

```moonbit
pub fn Solver::clause_count(Self) -> Int32
```

**参数**：无。

**返回值**：已追加的原始子句条数（不含学习子句）。

**错误/Unknown 语义**：不抛异常。

**最小示例**：

```moonbit
let n = solver.clause_count()
```

### `Solver::clear_learnts`

**用途**：丢弃学习库和关联搜索状态。

**签名**：

```moonbit
pub fn Solver::clear_learnts(Self) -> Unit
```

**参数**：无。

**返回值**：`Unit`。保留原始子句、累计统计、已知 UNSAT 标记与 `ema_alpha` 配置；下次求解会重新安装全部原始子句。

**错误/Unknown 语义**：不抛异常。

**最小示例**：

```moonbit
solver.clear_learnts()
```

### `Solver::cumulative_statistics`

**用途**：查询所有求解的累计统计。

**签名**：

```moonbit
pub fn Solver::cumulative_statistics(Self) -> Statistics
```

**参数**：无。

**返回值**：累计 `Statistics`；每次 `solve` / `solve_with_proof` 的统计按字段相加，`peak_learnt_clauses` 取最大值。

**错误/Unknown 语义**：不抛异常；被已知 UNSAT 短路返回的调用统计为零。

**最小示例**：

```moonbit
let total = solver.cumulative_statistics()
```

### `Solver::is_known_unsat`

**用途**：查询是否已在根层判定原公式不可满足。

**签名**：

```moonbit
pub fn Solver::is_known_unsat(Self) -> Bool
```

**参数**：无。

**返回值**：`true` 时后续 `solve` 不再进入搜索，直接返回 `Unsat`。

**错误/Unknown 语义**：不抛异常；只有 `reset`（以及带有空核心的新 UNSAT 结果）会更新该状态。

**最小示例**：

```moonbit
if solver.is_known_unsat() {
  println("formula is permanently UNSAT")
}
```

### `Solver::learnt_clause_count`

**用途**：查询当前持久学习库条数。

**签名**：

```moonbit
pub fn Solver::learnt_clause_count(Self) -> Int32
```

**参数**：无。

**返回值**：本次调用结束后的存活学习子句数；可能短暂超过 `max_learnts` 目标，因为根层原因子句会被锁定。

**错误/Unknown 语义**：不抛异常。

**最小示例**：

```moonbit
let learnt = solver.learnt_clause_count()
```

### `Solver::new`

**用途**：创建增量求解器。

**签名**：

```moonbit
pub fn Solver::new(max_learnts? : Int32) -> Self
```

**参数**：`max_learnts` 默认 `20_000`；负值取消限制。它是精简目标而非硬内存上限；硬上限由 `set_hard_max_learnts` 单独设置，默认 `0`（关闭）。

**返回值**：空公式、空学习库的新 `Solver`，硬上限为 `0`。

**错误/Unknown 语义**：不抛异常。

**最小示例**：

```moonbit
let solver = @src.Solver::new()
```

### `Solver::reset`

**用途**：清空公式、学习库、累计统计和已知 UNSAT 标记。

**签名**：

```moonbit
pub fn Solver::reset(Self) -> Unit
```

**参数**：无。

**返回值**：`Unit`；恢复为新建状态，`solve_calls` 也归零；`max_learnts`、`hard_max_learnts` 与 `ema_alpha` 配置保留。

**错误/Unknown 语义**：不抛异常。

**最小示例**：

```moonbit
solver.reset()
```

### `Solver::set_ema_alpha`

**用途**：设置增量求解器的确定性 EMA 活动度系数。

**签名**：

```moonbit
pub fn Solver::set_ema_alpha(Self, Double) -> Unit raise
```

**参数**：`alpha`。`0.0` 恢复经典 VSIDS（默认）；`0 < alpha <= 1` 时每次冲突登记变量后按 `(1 - alpha) * activity + alpha` 更新活动度。显式传入 `0.0` 与从未调用等价。

**返回值**：`Unit`；设置同时作用于底层搜索状态，并在 `clear_learnts` / `reset` 后保留。

**错误/Unknown 语义**：负数、大于 `1` 或 NaN 抛出 `ParseError`，当前设置不变。假设求解与最小核心不读取该设置。

**最小示例**：

```moonbit
let solver = @src.new_solver()
solver.set_ema_alpha(0.25) // 或 0.0 关闭
```

### `Solver::set_hard_max_learnts`

**用途**：设置增量求解器的学习库硬上限。

**签名**：

```moonbit
pub fn Solver::set_hard_max_learnts(Self, Int32) -> Unit raise
```

**参数**：`cap`。`0` 关闭硬上限（默认）；正数表示存活学习子句（含锁定子句、单元与二值子句）的上限。加入新学习子句前若已达上限，先按现有策略精简；精简后仍达到上限则本次求解返回 `Unknown("学习库硬上限 <cap> 已到达")`，且不加入该子句，学习条数不会因学习继续增长。软目标 `max_learnts` 不受影响。

**返回值**：`Unit`；设置在 `clear_learnts` / `reset` 后保留，可在两次求解之间收紧或放宽。

**错误/Unknown 语义**：`cap < 0` 抛出 `ParseError`，当前设置不变。已经积累的学习子句不会被立即删除；下一次需要加入新学习子句时才会按上限精简。

**最小示例**：

```moonbit
let solver = @src.new_solver()
solver.set_hard_max_learnts(1_000) // 0 表示关闭
```

### `Solver::set_inprocessing`

**用途**：设置增量求解器的搜索期 proof-safe 化简开关。

**签名**：

```moonbit
pub fn Solver::set_inprocessing(Self, Bool) -> Unit raise
```

**参数**：`enable`，默认 `false`。启用后，求解器在决策层 0 每 1000 次冲突执行一遍化简，并在每次增量/假设调用回到根层后执行；只处理 `index >= first_learnt` 的学习子句区，跳过 `protect` 指定的刚学子句与原因链锁定的子句。允许的操作仅限重复文字按首次顺序去重、删除重言式学习子句、删除被根层真值文字满足且未被 `reasons` 引用的学习子句；不新增非重言子句，也不改变非重言子句的文字集合（仅移除重复出现的文字），不做 RAT/DRAT-UP，不修改原句区、赋值、层级或原因链。二元子句精炼未实现：无法在不引入 RAT 的前提下证明其保持可证性，按契约第 6 条回退为上述安全子集。删除时同步压缩 `clauses`/`lbds`、重映射 watch 下标与原因下标、递减存活学习计数；DRUP 路径按 `reduce_learnts` 的方式输出删除行。

**返回值**：`Unit`；设置在 `clear_learnts` / `reset` 后保留，对后续增量与假设求解生效。搜索状态与求解器持有同一标志。

**错误/Unknown 语义**：不因正常输入报错；签名保留 `raise` 以匹配公开接口。默认 `false` 时结论、统计与证明输出与未引入该功能时完全一致。

**最小示例**：

```moonbit
let solver = @src.new_solver()
solver.set_inprocessing(true)
```

### `Solver::solve`

**用途**：在当前公式上求解。

**签名**：

```moonbit
pub fn Solver::solve(Self, assumptions? : Array[Literal], budget? : Int32, deadline? : Deadline?) -> (SolveResult, Statistics, Array[Literal]) raise
```

**参数**：`assumptions` 默认空数组；`budget` 默认 `100_000`；`deadline` 默认 `None`。`max_learnts` 在构造 `Solver` 时固定；搜索期化简开关由 `Solver::set_inprocessing` 设置，默认关闭。

**返回值**：`(result, stats, core)`。`assumptions` 为空时等价于普通可满足性检查；UNSAT 时 `core` 是导致冲突的假设子集（不保证最小，空集表示原公式本身 UNSAT）。`stats` 是本次调用统计，不含之前的调用。

**错误/Unknown 语义**：假设变量非正、预算为负抛出 `ParseError`。预算/墙钟耗尽或学习库硬上限触发返回 `Unknown` 且 `core` 为空。跨调用保留学习库；每次结束撤销假设与非根层决策。

**最小示例**：

```moonbit
let (result, stats, core) = solver.solve(
  assumptions=[@src.literal(1)],
  budget=50_000,
)
```

### `Solver::solve_calls`

**用途**：查询已执行的求解次数。

**签名**：

```moonbit
pub fn Solver::solve_calls(Self) -> Int32
```

**参数**：无。

**返回值**：调用 `solve` / `solve_with_proof` 的累计次数，包括因已知 UNSAT 短路返回的调用；`reset` 后归零。

**错误/Unknown 语义**：不抛异常。

**最小示例**：

```moonbit
let calls = solver.solve_calls()
```

### `Solver::solve_with_proof`

**用途**：增量求解并返回本次调用的教学轨迹。

**签名**：

```moonbit
pub fn Solver::solve_with_proof(Self, assumptions? : Array[Literal], budget? : Int32, deadline? : Deadline?) -> (SolveResult, Statistics, Array[ProofStep], Array[Literal]) raise
```

**参数**：同 `Solver::solve`。

**返回值**：`(result, stats, proof, core)`；`proof` 是本次调用的 `ProofStep` 轨迹，不是可交给 DRUP/DRAT 检查器的流式证书。

**错误/Unknown 语义**：同 `Solver::solve`。增量学习库和增量子句不在证书格式覆盖范围内。

**最小示例**：

```moonbit
let (result, stats, proof, core) = solver.solve_with_proof(budget=50_000)
```

### `Statistics`

**用途**：求解统计。

**签名**：

```moonbit
#derive(Eq, @debug.Debug)
pub struct Statistics {
  decisions : Int32
  propagations : Int32
  conflicts : Int32
  restarts : Int32
  learnt_clauses : Int32
  deleted_clauses : Int32
  peak_learnt_clauses : Int32
  preprocessed_clauses : Int32
  preprocessed_literals : Int32
  eliminated_variables : Int32
}
```

**参数/字段**：
- `decisions`：决策数。
- `propagations`：传播轮次计数。
- `conflicts`：冲突数，也是预算计量单位。
- `restarts`：重启次数（Luby + LBD 窗口）。
- `learnt_clauses`：累计学习子句数，包含随后被删除的子句。
- `deleted_clauses`：被学习库精简删除的子句数。
- `peak_learnt_clauses`：本次调用中存活学习子句的峰值，含调用开始时保留的子句。
- `preprocessed_clauses` / `preprocessed_literals`：预处理净移除的子句/文字出现次数。
- `eliminated_variables`：有界变量消去（BVE）消除的变量数，不含根层传播固定的变量。

**返回值**：各求解入口的结果元组字段；增量求解器的 `cumulative_statistics` 返回累计值。

**错误/Unknown 语义**：统计不参与错误路径；`Unknown` 时返回截至停止点的统计。`deadline` 与 RSS 不在确定性承诺内；同一工具链、输入与预算下统计逐字段一致。

**最小示例**：

```moonbit
println("conflicts=\{stats.conflicts} learnt=\{stats.learnt_clauses}")
```

### `Sudoku`

**用途**：标准 9×9 数独描述。

**签名**：

```moonbit
#derive(Eq, @debug.Debug)
pub struct Sudoku {
  size : Int32
  givens : Array[Int32]
}
```

**参数/字段**：`size` 必须为 `9`；`givens` 长度必须为 `81`，按行优先排列，`0` 表示空格，取值 `0..9`。

**返回值**：结构体值；用 `sudoku` 构造。

**错误/Unknown 语义**：构造时不校验；`encode_sudoku` 校验并抛出 `ParseError`。冲突给定值编码为空子句。

**最小示例**：

```moonbit
let puzzle = @src.sudoku(9, Array::make(81, 0))
let size = puzzle.size
```
