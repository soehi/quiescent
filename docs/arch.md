# quiescent 架构约定

本文件是任务图的架构依据，记录当前源码可核查的分层、公开面、不变量与工程命令。算法细节与设计取舍以 [ARCHITECTURE.md](../ARCHITECTURE.md) 为准；两者冲突时，以源码和可复现命令的结果为准，并先修正文档。

## 1. 定位与 1.0 判据

quiescent 是 MoonBit 实现的单线程顺序 CDCL SAT 求解器。工业化目标是成为可被生产系统长期嵌入的确定性 SAT 组件，判据见 [ROADMAP.md](ROADMAP.md)：嵌入性、可信性、可度量、可运维、可维护。

当前版本 `0.9.0-rc1`（预发布候选），模块名 `soehi/quiescent`，源码根为仓库根（`source = "."`），许可证 Apache-2.0。公开 API 位于 `soehi/quiescent/src`，CLI 位于 `cmd/main`。

## 2. 模块分层

| 层 | 文件 | 职责 | 不变量 |
| --- | --- | --- | --- |
| 公共类型 | `src/types.mbt` | `Literal`、`Clause`、`Statistics`、`SolveResult`、`ProofStep`、公开入口 | 变量编号从 1 开始；输入子句不得带 `learnt=true` |
| CDCL 内核 | `src/solver.mbt` | 归一化、watched literals、传播、first-UIP、递归子句最小化、VSIDS / 可选 EMA 堆、Luby + LBD 窗口重启、学习库精简、假设求解、`SearchState` | 同工具链、同输入、同预算下结论与统计可复现 |
| 预处理 | `src/preprocess.mbt` | 根层单元传播、纯文字消除（默认关闭）、有界 SSR/BVE 与模型重建 | 默认路径 proof-safe；BVE 不接入证书、假设与增量 |
| 搜索期化简 | `src/inprocessing.mbt` | 学习子句重复文字去重、重言式与根层满足子句删除的纯判定 | 只读判定，确定性顺序；主 pass 在 `src/solver.mbt`，默认关闭 |
| 墙钟上限 | `src/deadline.mbt` | `Deadline` 与超时诊断 | 秒表只影响 `Unknown`，不参与确定性统计 |
| DIMACS | `src/dimacs.mbt` | 带行列/偏移诊断的解析与序列化 | 畸形输入抛 `ParseError`，不返回部分公式 |
| CNF 构建器 | `src/cnf.mbt` | 顺序分配变量、收集子句 | 变量单调递增，子句只追加 |
| 组合编码 | `src/puzzles.mbt` | 9×9 数独、N 皇后 | 编码结果可被 `satisfies` 独立复核 |
| 增量求解 | `src/incremental.mbt` | `Solver` 追加子句、多次求解、假设、重置 | 跨调用保留根层 trail、watch、学习子句、VSIDS/EMA 与相位 |
| DRUP | `src/drup.mbt` | 流式 UNSAT 证书 | 只有 `Unsat` 且退出码 `20` 时证书完整 |
| CLI | `cmd/main/main.mbt` | `solve`、`sudoku`、`queens`、`encode` | 退出码 `0/1/2/10/20`，错误写 stderr |

## 3. 公开 API 面

`moon info` 生成的 `src/pkg.generated.mbti` 是公开面的唯一事实来源。`pkg.generated.mbti` 被 `.gitignore` 忽略，因此 API 冻结需要在 `docs/` 下保存可提交的基线（例如 `docs/api-baseline.txt`），并由脚本对照。

当前公开入口：

- `solve`、`solve_without_proof`、`solve_with_deadline`、`solve_with_drup`
- `solve_with_assumptions`、`solve_with_minimal_core`、`minimize_assumptions`
- `Solver::new` / `solve` / `solve_with_proof` / `add_clause` / `add_literals` / `reset` / `clear_learnts` / `set_ema_alpha` / `set_hard_max_learnts` / `set_inprocessing` / `is_known_unsat` / `learnt_clause_count` / `clause_count` / `solve_calls` / `cumulative_statistics`
- `parse_dimacs`、`format_dimacs`、`literal`、`make_clause`、`make_learnt_clause`、`satisfies`
- `CnfBuilder`、`sudoku` / `encode_sudoku`、`n_queens` / `encode_n_queens`、`preprocess`、`make_deadline`

结果契约：`Sat(model)` 必须能被 `satisfies(clauses, model)` 复核；`Unsat` 需要外部证据时走 `solve_with_drup`；`Unknown(reason)` 表示预算、墙钟或学习库硬上限耗尽；`ParseError` 表示调用方输入问题，其他 `Failure` 表示环境或 I/O 错误。

## 4. 数据结构与确定性

- `Literal { variable : Int32, negated : Bool }`；`lit_code(lit) = variable * 2 + (negated ? 1 : 0)`。
- `Clause { literals : Array[Literal], learnt : Bool }`；求解器内部拒绝外部传入的 `learnt=true`。
- 关键平行数组：`lbds`、`assign`、`levels`、`reasons`、`trail`、`boundaries`、`saved`、`activity`。
- watched literals 的键是“被监视文字取反后的 code”；watch 列表顺序由子句加入顺序和传播移动顺序决定，不使用哈希迭代顺序。
- VSIDS 使用固定总序：活动度高者优先，相等时变量编号小者优先；活动度超过 `1e100` 时整体缩放。
- 可选 EMA 活动度默认关闭（`ema_alpha = 0.0`）；`0 < alpha <= 1` 时每个冲突登记的变量按 `(1 - alpha) * activity + alpha` 更新，活动度恒在 `[0, 1]`，复用同一固定总序。入口边界：`solve` / `solve_without_proof` / `solve_with_drup` 带 `ema_alpha~`，CLI 为 `--ema` / `--ema-alpha` 与 `Solver::set_ema_alpha`；`solve_with_deadline`、假设求解与最小核心不带 EMA。
- 冲突分析为 first-UIP；学习子句先做递归最小化，再按第二高决策层确定回溯层。
- 重启由 Luby 序列与最近 50 条学习子句的 LBD 窗口共同决定，全部为整数统计，不读墙钟。
- 学习库精简保留原始/单元/二值/`LBD <= 4`/locked/protect 子句，其余 `LBD > 4` 且长度 > 2 的学习子句删除。
- 搜索期 proof-safe 化简默认关闭。启用时只在决策层 0 每 1000 次冲突及增量调用回到根层后遍历 `index >= first_learnt`，跳过 protect 与原因链锁定子句；只做重复文字去重、删除重言式、删除被根层真值满足且未锁定的学习子句。删除同步压缩 `clauses`/`lbds`、重映射 watch 与原因下标；不新增非重言子句，也不改变非重言子句的文字集合（仅移除重复出现的文字），不做 RAT/DRAT-UP，不修改原句区。契约中的二元子句精炼未实现：无法在不引入 RAT 的前提下证明其保持可证性，按契约第 6 条回退为上述安全子集。
- 增量求解跨调用保留根层状态；每次调用结束撤销假设与非根层决策；根层 UNSAT 会短路后续求解。`set_inprocessing` 的设置在 `clear_learnts` / `reset` 后保留。

确定性承诺范围：同一 MoonBit 工具链、同一目标、同一输入、同一预算下，模型、结论与统计一致。`deadline`、进程 RSS、墙钟与跨平台浮点不在承诺范围内。

## 5. 构建、测试与验收命令

在仓库根目录执行：

```powershell
moon check --deny-warn
moon test --target native
moon test --target wasm-gc --release
moon test --target js
moon build --target native --release
```

CLI 验收：

```powershell
moon run cmd/main -- queens 4
moon run cmd/main -- solve examples/formula.cnf
moon run cmd/main -- solve examples/formula_sat.cnf
```

证书验收：

```powershell
moon build --target native --release
.\_build\native\release\build\cmd\main\main.exe solve --drup examples\bench\php_7_6.cnf > proof.drup
python -I -B scripts\check_drup.py examples\bench\php_7_6.cnf proof.drup
```

基准脚本：

```powershell
python -I -B scripts\bench_solver.py --runs 10
python -I -B scripts\bench_matrix.py --runs 2
python -I -B scripts\bench_public.py --manifest [MANIFEST] --budget 100000 --timeout 60 --repetitions 3
```

## 6. 已知边界

- 单线程、顺序搜索；无并行、无 GPU、无分布式。
- 搜索期 inprocessing 默认关闭；启用时只做上述 proof-safe 学习子句操作，不产生新的证明义务。`bounded_preprocess` 仍只用于无假设、无证书的一次性求解。
- `max_learnts` 是精简目标而非硬内存上限；根层原因子句会被锁定。可选 `hard_max_learnts`（默认 `0` 关闭）提供真正的存活学习子句硬上限：达到上限时先精简，仍无法降到上限以下则返回 `Unknown`，不加入新子句；锁定/单元/二值子句同样计入上限。
- 公开工业基准当前为 52 个 SAT Competition 2005–2011 工业/应用实例；5 秒上限下多数为 `UNKNOWN`，报告如实保留。
- `moonc v1.0.0-rc1` 的 `Array[String].join` 在 native release 下崩溃，影响 release 模式测试驱动；release CLI 与可执行程序不受影响。
- UNSAT 证书是 DRUP（DRAT 的子集），由 `scripts/check_drup.py` 与 PyPI `dratify` 验证；尚未接入 `drat-trim` 的 CI 矩阵。

## 7. 任务图执行约定

- 只由主代理写 `graph/graph.json` 与 `graph/graph.prg`；执行代理只读本文件与节点 `readonly`，只写节点 `files`。
- 节点交付必须保留相对执行前基准的实际 diff、验收命令退出码与原始输出；证据不足按未实现记录。
- 修改公开行为时同步更新 `ARCHITECTURE.md`、`docs/INTEGRATION.md` 与 `CHANGELOG.md`；修改基准结论时附机器、工具链、预算与命令。
- 未实际运行的检查不得写“通过”；只写“已验证”或“未验证”。
