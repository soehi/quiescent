# Changelog

本项目遵循[语义化版本](https://semver.org/lang/zh-CN/)。

## [Unreleased]

- 新增可选确定性 EMA 活动度：`solve` / `solve_without_proof` / `solve_with_drup` 增加 `ema_alpha? : Double = 0.0`，新增 `Solver::set_ema_alpha`；`0 < alpha <= 1` 时冲突登记变量按 `(1 - alpha) * activity + alpha` 更新，默认 `0.0` 完全走原 VSIDS 路径，统计逐字段不变。非法 alpha（负数、大于 1、NaN）抛出 `ParseError`。
- CLI 新增 `--ema`（默认 alpha `0.1`）与 `--ema-alpha FLOAT`（`0 < FLOAT <= 1`，隐含 `--ema`），可与 `--json` / `--proof` / `--drup` 组合；非法值退出码 `2`。`--drup` 路径同样接收 EMA 系数，输出证书仍由 `scripts/check_drup.py` 验证。
- 新增 `src/ema_test.mbt`：默认与 EMA 结论一致、SAT 模型复核、同输入统计可复现、非法 alpha 与 `Solver::set_ema_alpha` 路径；测试数 134 → 141。
- `docs/BENCHMARKS.md` 增加固定小集 A/B（同一预算、同一超时），记录默认与 EMA 的结论、冲突与墙钟；未观察到稳定收益时明确标注。

## [0.4.0] - 2026-12-01

- 新增学习库条数目标：所有一次性入口与 `Solver` 增加 `max_learnts~`（默认 20000，负值不限），CLI 增加 `--max-learnts N`；超出时优先删除高 LBD 的可删子句。根层赋值的原因子句、原始子句、单元、二值与刚学到的子句会被锁定，因此它是目标而非硬上限。`peak_learnt_clauses` 改为报告真实瞬时存活峰值（PHP(8,7) 限 100 时实测 2479），不再把精简后的保留数当作峰值。
- `Solver` 改为跨调用复用搜索状态：保留根层 trail、watch、学习子句、VSIDS 活动度与相位；每次调用结束时撤销假设与非根层决策。追加子句只对新子句做根层检查与传播，`clear_learnts` 重建全部搜索状态。原句区固定在数组前部，追加原句时整体右移学习子句并同步平移 watch 与原因链，保证按 LBD 压缩不会错改原句下标。新增顺序随机差分测试（80 组 6 变量公式、18 步追加/假设/清零）与交错追加回归（25 组、12 轮、限 6 条学习子句）。
- 新增 proof-safe 根层预处理并接入全部求解入口：线性 occurrence/worklist 单元传播，固定赋值写入根层 trail、删除被满足子句；`Deadline` 每约 1024 个工作单元检查。预处理直接判定 UNSAT 时计一次冲突；`budget=0` 时跳过预处理。
- 新增有界 self-subsuming resolution 与变量消去（BVE）及 SAT 模型重建：`solve_without_proof(bounded_preprocess=true)` 与 CLI `--bounded-preprocess` 显式开启；不生成证书、不支持假设与增量，与 `--proof` / `--drup` 同用时拒绝。
- `Statistics` 新增 `preprocessed_clauses`、`preprocessed_literals`、`eliminated_variables`；CLI 统计行与 `--json` 同步输出。
- 预处理后的 DRUP 证书不补行，由检查器从原公式重现化简；`check_drup.py` 与 `dratify` 在 PHP(7,6)、PHP(8,7)、带单元变体与发生学习库删除的变体上验证通过。CI 增加覆盖根层化简、冲突学习与删除事件的证书用例。
- 新增 `scripts/fetch_public.py`、`scripts/fetch_industrial.py` 与 `scripts/bench_public.py`：从 SATLIB 下载固定 50 个 DIMACS 实例、按 benchmark-database.de 实例 id 固定 52 个 SAT Competition 工业/应用赛道实例，均缓存到仓库外并按 SHA-256 校验；与 MiniSat22 同机多次对照，输出 PAR-2、冲突、RSS 与统计一致性，报告见 `docs/PUBLIC-BENCHMARKS.md` 与 `docs/PUBLIC-BENCHMARKS-INDUSTRIAL.md`。
- 新增 `cmd/bench_incremental` 与 `docs/INCREMENTAL-BENCHMARK.md`：同一 release 可执行文件对照持久状态与每轮重建，7 轮 PHP 守卫载荷为 568 vs 2564 冲突、约 10.4 vs 49.0 ms。
- 新增 `src/preprocess.mbt` 及预处理/增量测试；总计 120 项测试在 native、wasm-gc release、js 三目标通过。
- 已知工具链问题：`moonc v1.0.0-rc1+3c0520448` 的 core `Array[String][:].join` 在 native release 下对单元素数组崩溃；基准程序改用本地拼接，`moon test --release --target native` 的测试驱动仍会因此以 `0xC0000005` 退出，release CLI 与可执行程序不受影响。
- 调整 `root propagation detects unsat without search`、`empty clause is unsat`、`DRUP ends with the empty clause only when UNSAT` 等测试以适配预处理短路。

## [0.3.0] - 2026-12-01

- 冲突分析后加入 MiniSat `ccmin_mode=2` 递归子句最小化（`lit_redundant` / `minimize_learnt`）：PHP(7,6) 冲突数从 834 降到 641（-23%），PHP(8,7) 持平；50 个工业实例的结论与总冲突数（175258）与改动前一致，无回归。
- 重启策略加入 Glucose 风格 LBD 滑动窗口（最近 50 条学习子句，整数交叉相乘、无墙钟），Luby 序列保留为强制兜底。实验中的“每 500 冲突强制根层重启”会使 PHP(8,7) 冲突数从 8497 增至 60192，已移除，精简仍只在自然重启时执行。
- 回归测试 `learnt database deletion preserves UNSAT correctness` 改用 PHP(8,7)，覆盖学习库精简路径。
- 新增 `scripts/gen_instances.py` 与 `scripts/bench_matrix.py`：本地确定性生成 50 个工业规模实例（PHP、随机 3-SAT、Tseitin、图着色），矩阵基准校验 SHA-256、DIMACS 头与跨运行统计确定性；实例集位于 `examples/bench/industrial/`，报告见 `docs/BENCHMARKS.md` 第 7 节。
- 新增 `scripts/bench_compare.py`：同机对照 PySAT 的 MiniSat22 / Glucose3 / CaDiCaL，结论不一致时以非零状态退出；需要 `pip install python-sat`。
- 用独立 DRAT 检查器 `dratify` 0.1.11 验证 `examples/bench/php_7_6.cnf` 的 UNSAT 证书（`ok=True`、`reached_empty=True`）；本机网络无法获取 `drat-trim` 源码，留待 CI 接入。
- CI 增加 `dratify` 独立证书验证步骤（Linux job），固定版本 `0.1.11`。
- 新增 `Solver` 增量求解 API（`add_clause` / `add_literals` / `solve` / `solve_with_proof` / `cumulative_statistics` / `learnt_clause_count` / `clear_learnts` / `reset` / `is_known_unsat`）。学习子句跨调用持久化，条数受 `max_learnts` 限制；根层判定的 UNSAT 会短路后续求解。
- 新增 `docs/ROADMAP.md`，定义 1.0 判据与 M1–M4 里程碑；增量求解的首个里程碑为 v0.3.0。
- 增加增量求解与一次性入口的随机差分测试（30 组 3-SAT、20 组假设），验证结论一致与模型复核。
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
