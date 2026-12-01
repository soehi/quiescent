# Changelog

本项目遵循[语义化版本](https://semver.org/lang/zh-CN/)。

## [Unreleased]

- 增加 `solve_with_drup` 与 `solve --drup`。UNSAT 证书包含学习子句、删除事件与最终空子句，可通过独立的 Python 检查器复验。
- 重启精简学习库时原地压缩子句和 watch，重映射赋值原因，释放已删除子句的引用；普通 CLI 求解跳过轨迹记录。
- 修复非顺序回溯误撤销目标层、根层蕴含未纳入回溯边界，以及 phase saving 极性错误。
- 以同步缓冲 I/O 和无分配 DIMACS 分词规避本机 Windows release CLI 崩溃。CLI 错误写入 stderr 并退出 `2`，帮助正常输出并退出 `0`。
- CI 改为直接验证 native release CLI，并检查非平凡 UNSAT 证书以及拒绝伪造证书。
- 新增 `Deadline`、`make_deadline` 与 `solve_with_deadline`，所有求解入口接受 `deadline~`；CLI 新增 `--timeout-ms N`，计时覆盖输入读取与解析，超时返回 `Unknown`（退出 `1`）。
- `Statistics` 新增 `peak_learnt_clauses`，记录存活学习子句峰值；CLI 统计行新增 `peak_learnt=N`。
- 新增 `scripts/bench_solver.py` 重复测量脚本与 PHP(8,7) 回归数据。
- CLI 统计后新增 `c memory peak_rss_kb=N` 进程峰值内存；新增 `-V` / `--version`。
- CLI 新增 `solve --json`：单行输出结果、模型、统计和峰值内存，与 `--proof` / `--drup` 互斥。
- 新增 `satisfies(clauses, model)`，供下游独立复核 SAT 模型；库在 `js` 目标下通过全部测试。
- 新增 `solve_with_minimal_core` 与 `minimize_assumptions`：用删除式收缩把假设核心变为极小核心，统计按累计工作量报告。
- 新增 [集成指南](docs/INTEGRATION.md)，记录 API 契约、超时语义、证书验收与部署检查清单。

## [0.2.0] - 2026-12-01

### 新增

- 新增 `solve_with_assumptions(clauses, assumptions, budget~)`：按给定顺序把假设作为决策文字，返回 `(SolveResult, Statistics, Array[ProofStep], Array[Literal])`；UNSAT 时第四项是导致冲突的假设子集（不一定最小，空集表示原公式本身 UNSAT）。
- `Statistics` 新增 `deleted_clauses` 字段，记录学习库精简累计删除的子句数；`learnt_clauses` 明确为累计学习数（含已删除）。
- CLI 统计行新增 `deleted=N`。
- 新增根目录 `ARCHITECTURE.md`、`docs/BENCHMARKS.md`、`申报书.md`。
- 新增 `examples/bench/` 固定输入：固定种子随机 3-SAT 与 PHP(7,6)。
- 新增 VSIDS 二叉最大堆、LBD 学习库精简、假设求解、边界/畸形 DIMACS 输入的白盒与黑盒测试。

### 改进

- 决策变量选择由线性扫描改为二叉最大堆；比较规则保持“活动度大者优先，相等时变量编号小者优先”，在边界修复前实测固定样例的模型与统计逐项不变。
- 学习库在 restart 时按 LBD 精简：保留单元、二值、LBD <= 4 以及仍被根层赋值引用的子句；每 500 次冲突最多触发一次，默认删除 LBD > 4 且长度 > 2 的子句。
- 测试从 40 项扩展到 64 项，覆盖空公式、空子句、重复文字、重言式、超长（>1000 文字）子句、声明变量数不足、尾部注释、CRLF、UTF-8 BOM、截断 DIMACS、随机假设核心差分验证与学习库删除回归。

### 修复

- 修复回溯/重启后 `boundaries` 未截断导致的决策层边界错位。该缺陷会让后续回溯弹错 trail 位置，造成重复赋值与冲突分析失败；在 100 变量固定种子随机 3-SAT 上稳定复现“缺少蕴含原因”。修复后 8 皇后统计由 `decisions=106 conflicts=100` 降为 `decisions=25 conflicts=13`，模型经测试独立验证满足全部约束。
- `enqueue_learnt` 增加内部断言：断言文字在回溯后必须未赋值。

## [0.1.1] - 2026-11-30

### 修复

- 修复根层传播边界与根层学习单元回溯后被删除的问题。
- 修复数独编码器共享 seen 数组导致的误判 UNSAT。
- 修复皇后对角线编码产生非法变量编号。
- 修复数独模型到 9×9 单元格的映射及 CLI 输出。
- 加入 phase saving 与 Luby 重启，稳定求解 8 皇后。

## [0.1.3] - 2026-12-01

- CLI 文件读取改用 MoonBit 核心异步文件 API，消除原生 C stdio 生命周期导致的崩溃。
- 修复 solve/sudoku 的 SAT/UNSAT 退出码，统一为 10/20。

## [0.1.2] - 2026-12-01

- 修复根层传播后回溯边界，避免删除根层蕴含赋值。
- 修复学习单元入队后的根边界维护。
- 修复 DIMACS 字面量首个数字被跳过的解析缺陷，并支持子句尾部注释。
- 修复 N 皇后对角线编码的负变量编号。
- 测试扩展为 40 项，包含 2 变量全部子集穷举和 20,000 个确定性随机公式差分验证。

## [0.1.1] - 2026-12-01

- 完善 CLI、示例与跨平台 CI。

## [0.1.0] - 2026-11-30

首个版本，模块名 `soehi/quiescent`，源码根目录为仓库根（`source = "."`），许可证 Apache-2.0。

### 核心求解器

- 提供顺序 CDCL SAT 求解内核，非并行实现。
- 提供 `solve(clauses, budget)`，返回 `(SolveResult, Statistics, Array[ProofStep])`。
- 提供 `solve_without_proof`，可关闭结构化学习子句轨迹记录。
- 实现 watched literals、冲突分析、学习子句、活动度启发式与 Luby 重启。
- 变量编号与搜索顺序确定；同一工具链、输入与预算下可复现求解过程。
- 提供 SAT、UNSAT、UNKNOWN 结果，以及决策、传播、冲突、重启和学习子句统计。

### 公共 API 与接口

- 提供 `Literal`、`Clause`、`Statistics`、`SolveResult`、`ProofStep` 和 `ParseError`。
- 提供 `literal` 构造器与 DIMACS CNF 解析/输出接口。
- 提供 CNF 约束构建器，以及数独和 N 皇后编码接口。
- 提供 CLI：`solve`、`sudoku`、`queens`、`encode`，支持标准输入和证明轨迹输出。

### 示例与工程

- 增加 `examples/solved.sudoku`、`examples/unsat.sudoku`、`examples/queens.txt`、`examples/formula.cnf` 和 `examples/formula_sat.cnf` 示例输入。
- 增加 `docs/DEMO.md` 可复现演示说明。
- 穷举 2 变量全部非空子句集合，并以 20,000 个固定种子随机公式对拍暴力枚举。
- 增加 Ubuntu、macOS、Windows CI，覆盖检查、格式、测试、release 构建和 CLI 示例。
- 增加简体中文文档、项目简介与 Apache-2.0 归属说明。

### 限制

- 顺序执行，不是商业或工业 SAT 求解器。
- 证明轨迹用于教学与研究，不是独立的 DRUP/DRAT 证书。
- 未进行大规模性能基准测试，不声明具体性能或可扩展性数字。
- CLI、编码器和示例的可用状态以仓库当前源码、测试和构建结果为准。

[0.1.0]: https://github.com/soehi/quiescent/releases/tag/v0.1.0
