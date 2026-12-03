# quiescent 架构说明

本文描述 `soehi/quiescent 0.9.0-rc1` 的分层、核心数据结构、搜索流程与确定性来源。项目是顺序 CDCL 求解器，定位为教学/研究工具，不是工业级 SAT 求解器。

## 1. 分层

| 层 | 文件 | 职责 |
| --- | --- | --- |
| 公共类型 | `src/types.mbt` | `Literal`、`Clause`、`Statistics`、`SolveResult`、`ProofStep`、公开 API |
| CDCL 内核 | `src/solver.mbt` | 归一化、watched literals、传播、first-UIP、递归子句最小化、VSIDS 堆、Luby + LBD 窗口重启、学习库精简与条数目标、假设求解、可复用 `SearchState` |
| 预处理 | `src/preprocess.mbt` | 线性根层单元传播、纯文字消除（默认关闭）、有界 SSR / BVE 与模型重建、化简统计 |
| 搜索期化简 | `src/inprocessing.mbt` | 学习子句去重、重言式与根层满足判定的纯函数；主 pass 在 `src/solver.mbt`，默认关闭 |
| 墙钟上限 | `src/deadline.mbt` | 基于标准库单调时钟的 `Deadline` 与超时诊断 |
| DIMACS | `src/dimacs.mbt` | 带行列/偏移诊断的 CNF 解析与序列化 |
| CNF 构建器 | `src/cnf.mbt` | 顺序分配变量、收集子句 |
| 组合编码 | `src/puzzles.mbt` | 9×9 数独与 N 皇后到 CNF |
| 增量求解 | `src/incremental.mbt` | `Solver`：追加子句、多次求解；跨调用保留根层 trail、watch、学习子句、VSIDS 活动度与相位 |
| CLI | `cmd/main/main.mbt` | `solve`、`sudoku`、`queens`、`encode`，退出码 10/20 |
| 测试 | `src/*_test.mbt` | 黑盒、白盒、随机差分与边界输入 |

公开入口：

- `solve(clauses, budget~, deadline~, hard_max_learnts~, inprocessing~)` → `(SolveResult, Statistics, Array[ProofStep])`
- `solve_with_assumptions(clauses, assumptions, budget~, deadline~, inprocessing~)` → `(SolveResult, Statistics, Array[ProofStep], Array[Literal])`
- `solve_without_proof(clauses, budget~, deadline~, max_learnts~, bounded_preprocess~, hard_max_learnts~, inprocessing~)` → `(SolveResult, Statistics)`
- `solve_with_deadline(clauses, deadline_ms~, budget~)` → `(SolveResult, Statistics)`
- `solve_with_drup(clauses, emit~, budget~, deadline~, hard_max_learnts~, inprocessing~)` → `(SolveResult, Statistics)`
- `Solver::new(max_learnts~)`、`Solver::set_hard_max_learnts(cap)`、`Solver::set_inprocessing(enable)` 与 `Solver::solve(assumptions~, budget~, deadline~)` → 增量求解；`add_clause` 累积公式，搜索状态跨调用复用，见 `docs/INTEGRATION.md` 5.1 与 5.3
- `make_deadline(milliseconds~)` → `Deadline`
- `satisfies(clauses, model)` → `Bool`，独立复核 SAT 模型
- `solve_with_minimal_core(clauses, assumptions, budget~, deadline~)` → `(SolveResult, Statistics, Array[ProofStep], Array[Literal])`
- `minimize_assumptions(clauses, core, budget~, deadline~)` → `(Array[Literal], Statistics)`

## 2. 数据表示

- `Literal { variable : Int32, negated : Bool }`，变量编号从 1 开始。
- 编码 `lit_code(lit) = variable * 2 + (negated ? 1 : 0)`，用于 trail、seen 与 watch 键；`literal_from_code` 还原。
- `Clause { literals : Array[Literal], learnt : Bool }`。求解器内部拒绝输入中的 `learnt=true`。
- 子句输入先经过 `normalize_clauses`：拒绝非正变量、去重同一变量、整句重言式直接丢弃，并返回实际最大变量编号。

与 `clauses` 平行的运行时数组：

| 数组 | 含义 |
| --- | --- |
| `lbds : Array[Int32]` | 学习子句加入时的 LBD |
| `assign` | `-1` 未赋值 / `0` 假 / `1` 真 |
| `levels` | 决策层，根层为 0 |
| `reasons` | 蕴含该赋值的子句下标；决策文字为 `-1` |
| `trail` | 已赋值文字 code，按赋值顺序 |
| `boundaries` | `0` 项为根层 trail 结束位置，其余项为对应决策层的 trail 起点 |
| `saved` | phase saving 的偏好极性 |
| `activity` | VSIDS 活动度（`Double`） |

## 3. Watched literals

每个子句监视两个字面量 `literals[0]`、`literals[1]`。watch 表的键是“被监视文字取反后的 code”，即当该文字变假时，键对应的赋值使被监视文字为假。

- 添加子句时，为两个被监视文字分别 `add_watch(negate_lit(lit), clause_index)`。
- 传播处理 trail 中的真文字 `code`，取出 `watches[code]`，对每个子句检查哪个被监视文字为假。
- 若另一个被监视文字为真，子句已满足，保留 watch。
- 否则在其余文字中寻找“真或未赋值”的替换文字；找到则把假文字移出 watch 位置并 `add_watch` 新文字。
- 找不到替换且另一文字为假 → 冲突；另一文字未赋值 → 蕴含并入队。
- 精简时重映射 watch，并移除所有指向已删除子句的表项。传播只扫描存活子句。

watch 数组的顺序由子句加入顺序与传播时的移动顺序决定，不使用哈希迭代顺序。

## 4. 搜索主循环

进入主循环前，`solve_core` 先对归一化后的子句做 proof-safe 预处理（`src/preprocess.mbt`）：根层单元传播到不动点，固定赋值写入 trail 的不可回溯前缀，被满足子句删除；纯文字消除默认关闭。预处理直接导出矛盾时不进入搜索，计一次冲突。

每轮：

1. `propagate`：处理 `qhead` 之后的 trail 文字，返回冲突子句下标或 `None`。若启用 inprocessing、当前决策层为 0 且冲突计数达到下一个 1000 的整数倍，则在处理冲突前执行一遍 proof-safe 学习子句化简（见第 7 节）。
2. 有冲突：
   - 若 `decision_level == 0`：返回 `Unsat`（假设模式下核心为空集）。
   - 超过 `budget`：返回 `Unknown`。
   - `analyze` 做 first-UIP，得到学习子句与回溯层。
   - 若 `hard_max_learnts > 0` 且存活学习子句数已达上限：先精简；仍达到上限则返回 `Unknown("学习库硬上限 N 已到达")`，本冲突的学习子句不加入。
   - 回溯到目标层，学习子句入队。
   - 达到重启阈值则 restart；达到精简阈值则精简学习库。
3. 无冲突：
   - 若仍有假设未处理，按顺序把假设作为决策文字压入新决策层；已为真的假设建立空决策层以保持“假设下标 = 决策层”。
   - 否则从 VSIDS 堆取活动度最高且编号最小的未赋值变量，按 phase saving 的极性决策。
   - 堆空且无未赋值变量 → SAT，构造模型并独立校验全部输入子句。

回溯（`cancel_until`）从目标层下一层的起点撤销 trail 尾部赋值、记录 phase saving 极性、把变量重新插入 VSIDS 堆，并截断 `boundaries` 到目标层。根层传播结束后更新根层前缀，保留学习单元子句推出的赋值。0.2.0 修复了此前 `boundaries` 未截断的缺陷：旧实现把新决策层边界追加到错误下标，导致后续回溯弹错 trail 位置、重复赋值，并在部分随机公式上触发冲突分析失败。

## 5. First-UIP 冲突分析

`analyze` 从冲突子句出发：

- 对当前子句的文字：已见过（按变量）或根层文字跳过；当前决策层文字计入 `path_count`；更低层文字加入学习子句。
- 从 trail 顶部向下寻找最近一个 `seen` 文字，作为下一个要消解的文字 `p`；清除其 `seen`，`path_count -= 1`。
- 若仍有当前层文字，取 `reasons[p]` 继续消解；缺少原因则报内部诊断错误。
- 循环结束后 `learnt[0] = ¬p`，即第一个 UIP 的否定。
- 学习子句长度 > 1 时，把第二高决策层的文字交换到 `learnt[1]`，回溯层取该文字的决策层。

根层文字不参与学习子句，因此学习子句是原公式的逻辑推论。学习子句进入 `ProofStep::Add`；`Final` 标记搜索终止。该轨迹用于教学观察，不是 DRUP/DRAT 证明。

## 6. VSIDS / 可选 EMA 活动度二叉最大堆

`VarHeap` 保存 `heap`（变量编号）、`position`（变量在堆中的下标）、`present`（是否在堆中）。

比较器是固定总序：

```text
better(a, b) = activity[a] > activity[b]
           或 activity[a] == activity[b] 且 a < b
```

即活动度高者优先，活动度相等时变量编号小者优先。该规则与早期线性扫描的 `>` 比较完全一致，因此堆化本身不改变决策序列。

- 搜索开始前按编号 1..max_var 插入全部变量。
- 决策时反复 `pop`，跳过已赋值变量；取到第一个未赋值变量作为决策。
- `cancel_until` 把被撤销赋值的变量重新插入堆（`present` 为假时）。
- 冲突分析中每次 bump 活动度后，若变量仍在堆中则上浮恢复堆序。
- 变量被弹出后 `present=false`；重新插入时按当前活动度恢复位置。
- 默认 `ema_alpha = 0.0`：经典 VSIDS，每次 bump 累加 `variable_inc`，`variable_inc` 每次冲突除以 `0.95`；超过 `1e100` 时活动度整体乘以 `1e-100`，相对顺序不变，堆仍有效。
- `0 < ema_alpha <= 1`：同一冲突分析顺序中，每个被登记的变量执行一次确定性 EMA 更新 `activity = (1 - alpha) * activity + alpha`，活动度恒在 `[0, 1]`；不增长 `variable_inc`，不做缩放。不读取墙钟、随机源或哈希迭代顺序，因此同输入重复运行统计一致。两种模式共用同一总序比较器（活动度高优先，相等时变量编号小优先）。

## 7. 重启、phase saving 与学习库

- **子句最小化**：冲突分析得到 first-UIP 学习子句后，按 MiniSat `ccmin_mode=2` 对其余文字做递归冗余检查（`lit_redundant`，抽象层位掩码剪枝），删除被其他学习文字蕴含的文字，再重算回溯层。
- **Luby 重启**：`next_restart = conflicts + 100 * luby(2, restart_index)`；restart 撤销到根层，`decision_level = 0`，并截断 `boundaries`。
- **LBD 窗口重启**：维护最近 50 条学习子句的 LBD 滑动窗口与全局 LBD 总量，窗口满后用整数交叉相乘比较 `近期均值 * 0.7` 与全局均值，超过则提前重启并清空窗口；Luby 序列仍作为强制重启的兜底上界。全部输入为整数统计，不读取墙钟。
- **Phase saving**：回溯时记录变量的最后赋值极性，后续决策沿用。
- **LBD**：学习子句中出现过的不同决策层数量，用戳记数组计算，避免每次清空。
- **精简策略**：restart 时若 `conflicts >= next_cleanup`（初始 500，之后每次 +500）：
  - 保留原始子句、单元子句、二值子句、`LBD <= 4` 的子句；
  - 保留当前仍作为根层赋值原因的子句（locked）；
  - 保留刚刚学到的新子句（protect）；
  - 移除其余 `LBD > 4` 且长度 > 2 的学习子句。
- 在根层按原顺序压缩学习子句，释放被删文字的引用，并用旧到新下标表同步更新 watch 和赋值原因。watch 列表内的顺序保持一致。
- **可选搜索期 proof-safe 化简**（默认关闭）：决策层 0 每 1000 次冲突，以及增量调用回到根层后，遍历 `index >= first_learnt` 的学习子句区，跳过 protect 与原因链锁定子句；只做重复文字稳定去重、删除重言式、删除被根层真值文字满足且未被 `reasons` 引用的学习子句。删除后同步压缩 `clauses`/`lbds`、重映射 watch 与原因下标、递减存活计数；不新增非重言子句，也不改变非重言子句的文字集合（仅移除重复出现的文字），不做 RAT/DRAT-UP，不修改原句区与赋值/层级/原因链。DRUP 路径按 `reduce_learnts` 口径输出删除行；默认关闭时不进入该分支。
- `Statistics.learnt_clauses` 是累计学习数（含已删除），`deleted_clauses` 是累计删除数，存活学习子句数为二者之差；`peak_learnt_clauses` 记录该存活数的峰值，作为学习库内存占用的代理指标。

## 8. 假设求解与核心

`solve_with_assumptions` 把每个假设按给定顺序作为决策文字，占一个决策层：

- 假设变量未赋值：以期望极性赋值，不增加 `decisions` 统计。
- 假设已为真：建立空决策层，继续下一个假设。
- 假设已为假：调用 `analyze_final` 沿蕴含图反向收集参与冲突的决策文字，返回假设子集。
- 回溯到假设层之后，主循环会重新处理对应下标的假设，行为与 MiniSat 的 assumptions 流程一致。
- 根层冲突说明原公式本身 UNSAT，返回空核心。
- 核心保证：核心文字全部来自假设，且 `clauses ∧ core` 为 UNSAT；不保证最小。
- SAT 时模型会额外校验满足全部假设。

## 9. 确定性来源

1. **变量选择**：VSIDS 堆使用固定总序，无随机或时间种子；可选 EMA 模式只按冲突分析顺序做固定浮点更新，同样无墙钟、随机源与哈希迭代顺序依赖。
2. **容器顺序**：子句数组、trail、watch 数组、追溯顺序全部按插入/传播顺序确定；精简时可以任意顺序遍历哈希表中的 watch 列表，每个列表独立更新，保持内部顺序。
3. **重启与精简**：Luby 序列、LBD 窗口与冲突计数确定（无墙钟、无浮点）；精简条件、扫描顺序与保留规则确定。
4. **浮点**：活动度使用 `Double`，累计与缩放顺序固定；同一工具链与目标上可复现。跨平台浮点实现差异可能导致活动度出现极小偏差，因此不承诺跨平台逐位一致。
5. **随机测试**：随机公式与假设使用固定线性同余种子，不使用系统时间。

同一 MoonBit 工具链、相同输入与预算下，模型、统计和学习子句序列应一致。设置墙钟截止时间后，搜索结果取决于机器速度：截止时间检查按冲突数和决策数节流，超时返回 `Unknown`，因此这类运行不在确定性承诺范围内。

## 10. 正确性保障

- 输入归一化：去重、丢弃重言式、拒绝非法变量。
- SAT 模型在返回前由 `validate_model` 重新检查全部输入子句。
- `enqueue_learnt` 断言断言文字在回溯后未赋值，防止重复赋值。
- 测试覆盖：2 变量全部子集穷举、20,000 个固定种子随机公式对暴力枚举、2,000 个随机假设核心差分、PHP(8,7) 学习库删除回归、PHP(6,5) 递归最小化与 DRUP 行回归，以及空/畸形 DIMACS 输入。
- 学习子句删除不改变可满足性；PHP(8,7) 等 UNSAT 实例在大量删除后仍返回 UNSAT。
- 增量求解与一次性入口在 30 组随机 3-SAT 与 20 组随机假设上结论一致，SAT 模型额外复核；持久学习库被再次求解复用时结论不变。

## 11. 边界与不宣称

- 单线程、顺序搜索，不利用多核/GPU。
- `budget` 是冲突预算；`deadline` / `--timeout-ms` 是尽力而为的墙钟上限，不是硬实时保证。
- 增量求解（`src/incremental.mbt`）跨调用保留根层传播结果、watch 表、学习子句、VSIDS 活动度与相位，每次调用撤销假设和非根层决策；并行搜索未实现；搜索期 inprocessing 已实现但默认关闭，只做 proof-safe 学习子句清理；公开实例集评测见 `docs/BENCHMARKS.md` 第 8 节、`docs/PUBLIC-BENCHMARKS.md` 与 `docs/PUBLIC-BENCHMARKS-INDUSTRIAL.md`。
- 已实现递归子句最小化、LBD 窗口重启、proof-safe 根层预处理、有界 SSR / 变量消去、学习库条数目标、可选 EMA 活动度与可选搜索期 proof-safe inprocessing；EMA 与 inprocessing 默认关闭。EMA 公开入口边界为 `solve` / `solve_without_proof` / `solve_with_drup` 带 `ema_alpha~`，CLI 为 `--ema` / `--ema-alpha` 与 `Solver::set_ema_alpha`；inprocessing 入口为四个一次性求解函数的 `inprocessing~`、`Solver::set_inprocessing` 与 CLI `--inprocessing`。`solve_with_deadline`、假设求解与最小核心不带 EMA。纯文字消除默认关闭。
- `max_learnts` 是精简目标而非硬上限：正在作为根层赋值原因的子句会被锁定，实际存活可能短暂超出目标，`peak_learnt_clauses` 报告真实瞬时峰值。
- `hard_max_learnts` 是可选硬上限（默认 `0` 关闭）：加入新学习子句前检查存活条数（锁定/单元/二值子句计入），达到上限先精简，仍无法降到上限以下则返回 `Unknown` 且不加入该子句；因此存活学习子句不会因学习继续增长。一次性入口与 CLI `--hard-max-learnts` 可用，增量入口用 `Solver::set_hard_max_learnts`。默认路径的统计、DRUP 输出与增量状态不变。
- `ProofStep` 保留教学轨迹语义。无假设求解可通过 `solve_with_drup` 流式生成 UNSAT 证书，由独立的 RUP 检查器对照原始 CNF 验证。
- 不声明工业级性能、可扩展性或与商业求解器的对比结论。
