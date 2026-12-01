# Changelog

本项目遵循[语义化版本](https://semver.org/lang/zh-CN/)。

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
