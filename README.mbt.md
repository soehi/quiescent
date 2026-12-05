[![MoonBit](https://img.shields.io/badge/MoonBit-moonc%20v1.0.0--rc1-2563eb)](https://www.moonbitlang.com/)
[![CI](https://github.com/soehi/quiescent/actions/workflows/ci.yml/badge.svg)](https://github.com/soehi/quiescent/actions/workflows/ci.yml)
[![License](https://img.shields.io/badge/License-Apache--2.0-blue.svg)](LICENSE)

# quiescent

quiescent 是一个使用 [MoonBit](https://www.moonbitlang.com/) 实现的**确定性、顺序 CDCL SAT 求解器**。它以纯语义（内部使用可变数组）的 `solve(clauses, budget)` 为核心，返回可满足性结果、求解统计和结构化学习子句轨迹，并提供 `solve_with_assumptions` 假设求解、DIMACS CNF 解析/输出、CNF 约束构建器、数独/N 皇后编码与命令行工具。

项目的目标不是替代商业或工业级 SAT 求解器，而是提供一个无第三方运行时依赖、便于阅读和实验的求解器，服务于：

- MoonBit 函数式编程与算法教学；
- CDCL、冲突分析、watched literals、重启策略和求解统计的学习；
- 确定性实验、可复现研究与约束求解原型；
- 从简单 CNF 到数独、N 皇后等组合问题的编码实践。

> **独立性声明**：quiescent 是与现有本地项目完全独立的 MoonBit 模块，不引用、不依赖、不修改本地其他项目。`moon.mod` 中未声明任何依赖。

## 核心特性

- **顺序 CDCL 内核**：单线程执行，非并行求解器；实现冲突分析、递归子句最小化（ccmin_mode=2）、学习子句、watched literals、VSIDS 活动度启发式、LBD 学习库精简与 Luby + LBD 窗口重启。
- **VSIDS 二叉最大堆**：决策变量从堆顶取出，活动度高者优先；活动度相等时变量编号小者优先，与早期线性扫描的 tie-break 完全一致。
- **学习库管理**：restart 时按 LBD 精简学习子句，保留单元、二值、低 LBD（<= 4）与仍被引用的子句；`max_learnts` 设置条数精简目标（根层原因子句会被锁定，可能短暂超出），`Statistics.deleted_clauses` 记录累计删除数，`peak_learnt_clauses` 记录真实存活峰值。
- **预处理**：默认做 proof-safe 根层单元传播；`solve_without_proof(bounded_preprocess=true)` / `--bounded-preprocess` 额外启用有界 self-subsuming 与变量消去，并重建模型。
- **墙钟截止时间**：`Deadline` / `--timeout-ms` 提供尽力而为的墙钟上限；超时返回 `Unknown`。检查会节流执行，因此不保证硬实时截止。
- **确定性设计**：变量选择由固定比较器决定，容器遍历顺序固定；相同 MoonBit 工具链、输入与预算下，可复现学习子句与统计。
- **结构化证明轨迹**：`solve` 返回 `Array[ProofStep]`，记录 `Add(learned_clause)` 与 `Final`；也可通过 `solve_without_proof` 关闭记录。
- **假设求解**：`solve_with_assumptions` 在给定假设下求解，UNSAT 时返回导致冲突的假设子集（非最小核心）。
- **纯语义（内部使用可变数组）入口**：`solve` 接收原始子句并返回新结果，不要求调用方管理搜索状态；轨迹记录可单独关闭。
- **增量求解**：`Solver` 跨调用保留根层 trail、watch、学习子句、VSIDS 活动度与相位，每次调用撤销假设与非根层决策；支持追加子句、假设与重置，根层 UNSAT 会短路后续求解。
- **可组合接口**：提供 SAT 库 API、DIMACS 文本处理和 CNF 约束构建器。
- **内置示例与 CLI**：覆盖数独、N 皇后与 DIMACS CNF。
- **无第三方运行时依赖**：仅使用 MoonBit 标准库和项目自身代码。
- **Apache-2.0 许可证**：允许使用、修改与分发，见 [LICENSE](LICENSE)。

## 项目结构

```text
quiescent/
├── src/                  # MoonBit 核心库、DIMACS、编码器源码与测试
├── cmd/main/             # 原生 CLI
├── examples/             # 数独、N 皇后和 DIMACS 输入样例
│   └── bench/            # 固定种子随机 3-SAT 与 PHP 基准输入
├── docs/
│   ├── BENCHMARKS.md     # 固定环境与命令的实测基准
│   ├── DEMO.md           # 可复现演示步骤
│   ├── INTEGRATION.md    # 嵌入服务的 API 契约与部署清单
│   ├── ROADMAP.md        # 1.0 判据与 M1–M4 里程碑
│   └── GALLERY.md        # 实测成果与固定输出
├── .github/workflows/
│   └── ci.yml            # 跨平台 CI
├── ARCHITECTURE.md       # 分层、算法与确定性来源
├── 申报书.md             # 竞赛申报书
├── README.md             # 项目说明（仓库首页）
├── README.mbt.md         # moonbitlang.io 包页面简介（本文件）
├── CHANGELOG.md          # 版本变更
├── NOTICE.md             # 归属与许可证说明
├── moon.mod              # soehi/quiescent 0.9.1，source = .
└── LICENSE               # Apache-2.0
```

## 安装

### 环境要求

- MoonBit 工具链：`moonc >= v1.0.0-rc1（CI 安装 latest）`；
- 支持的目标平台：native、`wasm-gc`、`js` 等 MoonBit 标准目标；
- 可选：Git，用于克隆仓库和运行格式检查。

安装并验证 MoonBit：

```bash
moon version --all
```

应显示 `moonc >= v1.0.0-rc1（CI 安装 latest）`。安装方法参见 [MoonBit 官方文档](https://www.moonbitlang.com/)。

### 获取源码

```bash
git clone https://github.com/soehi/quiescent.git
cd quiescent
```

如果已在本地，直接进入项目根目录：

```bash
cd /path/to/quiescent
```

### 安装库与 CLI

MoonBit 模块无需安装第三方依赖。先检查并构建：

```bash
moon check --deny-warn
moon test --target native
moon test --target wasm-gc --release
moon test --target js
moon build --target native --release
moon build --target wasm-gc --release
```

CLI 位于 `cmd/main`，使用 `moon run cmd/main -- <参数>` 运行。把库嵌入服务时的结果契约、超时语义、证书验收与部署清单见 [集成指南](docs/INTEGRATION.md)。

### 作为依赖安装

从 mooncakes 安装发布版本 `0.9.1`：

```bash
moon add soehi/quiescent@0.9.1
```

## 快速开始

### 库 API

在消费包的 `moon.pkg` 中声明 `import { "soehi/quiescent/src" }`，并使用别名 `@src` 调用公开 API。`Literal` 用正整数 `variable` 和 `negated` 表示；变量编号从 `1` 开始。`Clause` 包含文字数组和 `learnt` 标记，调用 `solve` 时原始子句的 `learnt` 必须为 `false`。

```moonbit
///|
fn main {
  let clauses = [
    @src.make_clause([@src.literal(1)]),
    @src.make_clause([@src.literal(1), @src.literal(2)]),
    @src.make_clause([@src.literal(1, negated=true), @src.literal(2)]),
    @src.make_clause([@src.literal(2, negated=true)]),
  ]

  let (result, statistics, proof) = try @src.solve(clauses, budget=100_000) catch { _ => abort("unexpected solve error") }

  match result {
    @src.Sat(model) => println("SAT: \{model}")
    @src.Unsat => println("UNSAT")
    @src.Unknown(reason) => println("UNKNOWN: \{reason}")
  }
  println("decisions=\{statistics.decisions} conflicts=\{statistics.conflicts}")
}
```

返回值依次为 `(SolveResult, Statistics, Array[ProofStep])`：

| 类型 | 含义 |
| --- | --- |
| `Sat(Array[Literal])` | 找到满足所有子句的模型；正文字表示变量为真，负文字表示变量为假 |
| `Unsat` | 公式不可满足 |
| `Unknown(String)` | 未得到确定结论，例如冲突预算或墙钟截止时间耗尽 |
| `Statistics` | `decisions`、`propagations`、`conflicts`、`restarts`、`learnt_clauses`（累计学习数）、`deleted_clauses`（累计删除数）、`peak_learnt_clauses`（存活学习子句峰值） |
| `ProofStep::Add(Array[Literal])` | 添加一条学习子句 |
| `ProofStep::Final` | 搜索结束标记；需结合 `SolveResult` 判断 SAT 或 UNSAT |

不需要轨迹时使用：

```moonbit
///|
fn main {
  let clauses : Array[@src.Clause] = [
    @src.make_clause([@src.literal(1)]),
    @src.make_clause([@src.literal(1, negated=true)]),
  ]
  let (result, statistics) =
    @src.solve_without_proof(clauses, budget=100_000) |> unwrap()
  println("${result}, ${statistics}")
}
```

假设求解返回四元组，第四项是 UNSAT 时导致冲突的假设子集（不一定最小；空集表示原公式本身 UNSAT）：

```moonbit
///|
fn main {
  // (x1 ∨ x2)
  let clauses = [
    @src.make_clause([@src.literal(1), @src.literal(2)]),
  ]
  // 假设 ¬x1 与 ¬x2 同时成立
  let assumptions = [
    @src.literal(1, negated=true),
    @src.literal(2, negated=true),
  ]
  let (result, statistics, proof, core) =
    @src.solve_with_assumptions(clauses, assumptions, budget=100_000)
  match result {
    @src.Unsat => println("core=\{core}")
    @src.Sat(model) => println("SAT: \{model}")
    @src.Unknown(reason) => println("UNKNOWN: \{reason}")
  }
}
```

`core` 中的文字全部来自 `assumptions`；`clauses ∧ core` 仍为 UNSAT。SAT 模型必然满足全部假设。假设阶段不增加 `decisions` 计数，但会占用决策层。

`core` 不保证最小。需要极小核心时用 `solve_with_minimal_core`：它先正常求解，再逐项尝试删除假设，直到删除任一项都会变成可满足。也可以对已有的 UNSAT 核心调用 `minimize_assumptions`。两者返回的统计是首次求解与全部收缩检查的累计值；每次内部检查单独使用 `budget`，`deadline` 由所有内部检查共享。

独立复核 SAT 模型使用 `satisfies(clauses, model)`：它要求模型覆盖子句涉及的每个变量，并对矛盾取值或非正变量编号返回 `false`。下游可用它在信任求解结果前做一次本地校验。

需要墙钟上限时使用 `solve_with_deadline`，或把 `Deadline` 传给任一求解入口的 `deadline~` 参数。计时从创建 `Deadline` 开始，因此 CLI 能覆盖输入读取与解析：

```moonbit
///|
fn main {
  let deadline = @src.make_deadline(milliseconds=50) |> unwrap()
  let (result, statistics) =
    @src.solve_without_proof(clauses, budget=100_000, deadline=Some(deadline)) |> unwrap()
  // 也可直接：@src.solve_with_deadline(clauses, deadline_ms=50)
  println("\{result}, conflicts=\{statistics.conflicts}")
}
```

截止时间是搜索上限，不是硬实时保证：检查按冲突数与决策数节流，已完成根层冲突证明或已找到模型时仍返回确定结果。

### CLI

CLI 命令如下，具体构建产物名由 MoonBit 的可执行入口决定：

```bash
moon run cmd/main -- solve [--budget N] [--timeout-ms N] [--max-learnts N] [--bounded-preprocess] [--proof | --drup | --json] [--quiet] [FILE|-]
moon run cmd/main -- sudoku [FILE|-]
moon run cmd/main -- queens N
moon run cmd/main -- encode (sudoku FILE|queens N)
moon run cmd/main -- --version
```

- `solve` 求解 DIMACS CNF。`--budget` 设置冲突预算，`--timeout-ms` 设置包含输入解析在内的墙钟上限，`--max-learnts` 设置学习库条数精简目标，`--bounded-preprocess` 启用有界 SSR/BVE（不能与证书输出同用），`--proof` 输出学习轨迹，`--drup` 输出可检查的 UNSAT 证书，`--json` 输出单行机器可读结果，`--quiet` 抑制状态行。省略文件或使用 `-` 时从标准输入读取。SAT、UNSAT、Unknown 与输入或 I/O 错误分别退出 `10`、`20`、`1` 和 `2`。

`--json` 与 `--proof`、`--drup` 互斥，输出形如：

```json
{"result":"sat","model":[-1,2],"stats":{"decisions":1,"propagations":4,"conflicts":1,"restarts":0,"learnt_clauses":1,"deleted_clauses":0,"peak_learnt_clauses":1,"preprocessed_clauses":0,"preprocessed_literals":0,"eliminated_variables":0},"peak_rss_kb":7388}
```

UNSAT 时没有 `model`，Unknown 时改为 `"reason"` 字符串；退出码保持不变，便于同时用 JSON 字段和进程状态判断结果。
- `sudoku`：读取数独谜题并求解。
- `queens N`：求解 N 皇后问题。
- `encode`：把数独或 N 皇后编码为 DIMACS CNF，便于检查和复现。

示例：

```bash
# 求解 DIMACS 公式，显示统计与证明轨迹
moon run cmd/main -- solve --budget 100000 --proof examples/formula.cnf

# 从标准输入读取 DIMACS
cat examples/formula.cnf | moon run cmd/main -- solve -

# 求解数独
moon run cmd/main -- sudoku examples/solved.sudoku

# 求解 8 皇后
moon run cmd/main -- queens 8

# 将数独编码为 DIMACS
moon run cmd/main -- encode sudoku examples/solved.sudoku > sudoku.cnf
```

### DIMACS 样例

DIMACS CNF 是简单文本格式：以 `c` 开头的行是注释，`p cnf <变量数> <子句数>` 是问题声明，每个子句由若干整数组成，以 `0` 结尾；正整数表示正文字，负整数表示负文字。

```text
c (x1) ∧ (x1 ∨ x2) ∧ (¬x1 ∨ x2) ∧ (¬x2)
p cnf 2 4
1 0
1 2 0
-1 2 0
-2 0
```

该公式不可满足：第 1 条子句推出 `x1`，第 3 条子句随之推出 `x2`，与最后一条 `¬x2` 冲突。

可保存为 `examples/formula.cnf` 后运行：

```bash
quiescent solve --proof examples/formula.cnf
```

解析器忽略注释与问题声明中的元数据；输出格式由 CLI 入口实现。

## 确定性、统计与证明轨迹

### 确定性来自哪里

- VSIDS 二叉最大堆按固定总序取变量：活动度高者优先，相等时变量编号小者优先；
- 子句和文字顺序固定，不使用随机决策或时间种子；
- 冲突分析、LBD 精简、Luby 重启和轨迹记录均采用确定的顺序控制；
- 每个 watch 列表的传播与压缩均保留自身顺序。学习库压缩遍历各列表时，哈希表的遍历顺序不影响求解。

因此，**相同输入、相同工具链、相同预算且不设置墙钟截止时间**下，模型、统计与学习子句序列应保持一致。浮点活动度计算仍受目标平台浮点实现影响，跨平台逐位一致不作为本版本的承诺。设置 `Deadline` 后结果取决于机器速度，冲突预算仍是可复现的确定性上限。

### 统计指标

| 字段 | 含义 |
| --- | --- |
| `decisions` | 普通分支决策次数（不含假设阶段） |
| `propagations` | 传播轮次调用次数（不是蕴含文字数） |
| `conflicts` | 冲突次数 |
| `restarts` | 重启次数 |
| `learnt_clauses` | 累计学习子句数量（含随后被精简删除的子句） |
| `deleted_clauses` | 学习库精简累计删除的子句数量 |
| `peak_learnt_clauses` | 求解过程中存活学习子句数量的真实峰值（含跨调用保留） |
| `preprocessed_clauses` | 预处理净移除的子句数（默认路径与有界路径都统计） |
| `preprocessed_literals` | 预处理净移除的文字出现次数 |
| `eliminated_variables` | 有界变量消去的变量数（默认路径为 0） |

一次求解内的存活学习子句数为 `learnt_clauses - deleted_clauses`（原始子句永不删除）；增量求解时初始存活包含上一轮保留的子句，因此该值不超过 `peak_learnt_clauses`。

CLI 在统计行之后额外输出 `c memory peak_rss_kb=N`，记录整个进程的峰值常驻内存；该值来自操作系统，不属于 `Statistics`，也不由库接口提供。`-V` / `--version` 输出当前版本。

### 证明轨迹的边界

`ProofStep` 是面向教学与调试的**结构化学习子句追踪**：

- `Add(literals)`：记录 CDCL 推导并加入数据库的学习子句；
- `Final`：记录求解结束位置。

当前源码通过 `solve_with_drup(clauses, emit~, budget~, deadline~)` 单独提供流式证书。`emit` 接收一行带换行符的文本，写入失败时可以抛出错误并中止求解。只有返回 `Unsat` 时才会输出最终空子句，调用方应检查结果再保存或使用证书。`solve --drup` 将证书写入 stdout、将统计和诊断写入 stderr。求解和验收步骤见 [演示文档](docs/DEMO.md)。

## 性能边界

quiescent 定位为教学和研究工具，**不是商业或工业 SAT 求解器，也不参与工业吞吐竞赛**：

- **单线程、顺序执行**：不利用多核或 GPU，未实现并行搜索；
- **无常驻 inprocessing**：预处理只在每次求解入口内做有界化简，增量求解仅在同一进程内复用学习库；已实现二叉堆 VSIDS、phase saving、递归子句最小化、LBD 窗口 + Luby 重启、proof-safe 预处理与有界 SSR/BVE，以及可选确定性 EMA 活动度（默认关闭）；
- **预算语义**：`budget` 是冲突预算，预算耗尽返回 `Unknown`；`deadline` / `--timeout-ms` 是尽力而为的墙钟上限，超时也返回 `Unknown`，但受检查节流影响不保证精确到毫秒；
- **公开实例口径**：任何公开实例结果都必须连同机器、MoonBit 工具链、冲突预算与 PAR-2 口径一起解读；SATLIB DIMACS 50 例见 [docs/PUBLIC-BENCHMARKS.md](docs/PUBLIC-BENCHMARKS.md)，SAT Competition 工业/应用赛道 52 例见 [docs/PUBLIC-BENCHMARKS-INDUSTRIAL.md](docs/PUBLIC-BENCHMARKS-INDUSTRIAL.md)。轨迹、模型和子句均使用 MoonBit 数据结构，CLI 在 JSON 与统计行中报告进程峰值 RSS；
- **不声明未实测指标**：未针对大规模基准做性能声明，不宣称任何未经测试的速度、吞吐、可扩展性或与商业求解器的对比结论。

性能实验应固定 MoonBit 版本、构建目标、release/debug 模式、输入文件和预算，并记录 `Statistics` 与运行环境。

## 测试与 CI

本地验证：

```bash
moon version --all
moon check --deny-warn
moon fmt
moon test --target native
moon test --target wasm-gc --release
moon test --target js
moon build --target native --release
moon build --target wasm-gc --release
```

当前 native 160 项、wasm-gc release 与 js 各 158 项测试（0.4.0 发布时为 120；当前源码含 EMA、硬上限、inprocessing、证书、错误分类、API 覆盖与 CLI 版本同源回归；CLI 版本回归因 `cmd/main` 只支持 native 而只在 native 目标运行；三目标全绿），覆盖证书输出、写入失败、不同时机的回溯、2 变量全部非空子句集合穷举、20,000 个固定种子随机公式暴力差分、2,000 个随机假设核心差分、80 组 18 步增量序列差分、交错追加后学习库压缩的 watch 完整性、PHP(7,6) 学习库删除回归，以及空公式、空子句、重复文字、重言式、超长（>1000 文字）子句、声明变量数不足、尾部注释、CRLF、UTF-8 BOM、截断 DIMACS 等边界输入。

CI 在 Ubuntu、macOS 和 Windows 上运行，使用 MoonBit `latest` 工具链（当前为 moonc v1.0.0-rc1），覆盖类型检查、格式检查、native 与 `js` 测试、`wasm-gc` release 测试以及 native/wasm-gc 构建，并用固定版本 `dratify` 复核 UNSAT 证书。工作流固定 GitHub Actions 的 commit SHA，并上传 wasm 构建产物。

已知工具链缺陷（`moonc v1.0.0-rc1+3c0520448`）：core 的 `Array[String][:].join` 在 native release 下遇到单元素数组会崩溃，因此 `moon test --release --target native` 的测试驱动会以 `0xC0000005` 退出；release CLI 与 release 可执行程序正常运行，基准程序的字符串拼接已规避该问题。

格式检查：

```bash
moon fmt
git diff --exit-code
```

工作流文件见 [.github/workflows/ci.yml](.github/workflows/ci.yml)，演示步骤见 [docs/DEMO.md](docs/DEMO.md)。

## 发布说明

当前版本为 `0.9.1`，模块名 `soehi/quiescent`，库包路径 `soehi/quiescent/src`，许可证 `Apache-2.0`。已知限制见 [README 的已知限制](README.md#已知限制091) 与 [CHANGELOG](CHANGELOG.md)。

发布流程：

1. 更新 [CHANGELOG.md](CHANGELOG.md)；
2. 运行上述完整测试与构建命令；
3. 确认 `moon.mod` 的版本号、`moon.pkg` 与公开 API 一致；
4. 使用语义化版本递增：不兼容 API 变更升级主版本，向后兼容功能升级次版本，修复升级修订版本；
5. 创建发布标签并附上变更摘要。

本版本已包含 CLI、编码器与示例；可用范围以当前源码、测试和 CI 结果为准。

## 许可证

本项目采用 [Apache License 2.0](LICENSE)。你可以自由使用、复制、修改和分发，但需保留版权与许可证声明，并遵守 Apache-2.0 的条款。第三方归属说明见 [NOTICE.md](NOTICE.md)。
