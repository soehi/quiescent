# 路线图：从教学求解器到可嵌入组件

本文件定义 quiescent 的最终目标、验收判据与里程碑顺序。每个里程碑只承诺可验证的交付物，未完成项保持未勾选，不用"基本完成"描述。

## 0. 最终目标

**quiescent 1.0 = 可被生产系统长期嵌入的确定性 SAT 组件。**

满足以下五条判据才算达到：

1. **嵌入性**：增量求解 API（追加子句、多次求解、假设、重置），跨调用保留搜索状态；同一进程内可创建多个互不干扰的实例；公开 API 在 1.x 内向后兼容。
2. **可信性**：SAT 模型可由调用方独立复核；UNSAT 输出标准 DRAT，能被 `drat-trim` 等第三方检查器验证；求解器不要求使用方"信任内部结论"。
3. **可度量**：在公开工业实例集（SATLIB / SAT Competition 基准，至少 50 个可复现实例）上给出冲突数、墙钟时间与峰值内存；与至少一个成熟求解器（MiniSat 2.2 或 CaDiCaL）在同一机器上对照；超时与失败如实报告。
4. **可运维**：native、`wasm-gc`、`js` 三目标 CI；确定性承诺（同工具链、同输入、同预算 → 同结论与同统计）；明确的资源边界（冲突预算、墙钟上限、学习库上限）；输入错误与求解失败的分类契约。
5. **可维护**：架构文档与集成文档覆盖全部公开 API；回归集覆盖每个公开入口与历史缺陷；发布遵循 SemVer 并维护 CHANGELOG。

## 1. 当前状态

### v0.9.2 状态（2026-12-09）

- 2026-12-10 发布阻塞复探（ADOPT-06）：
  - 工具链：`moon version --all` 仍是 `moon 0.1.20261126 (ccd306a 2026-11-26)`、`moonc v1.0.0-rc1+3c0520448 (2026-11-26)`；MoonBit 正式版仍未发布。
  - 发布通道：`moon publish --dry-run` 的打包、`moon check` 与 zip 校验通过（141 tasks），服务器返回 `409 Conflict`「0.9.2 duplicate」；通道可达，`0.9.2` 已在注册表，`major > 0` 闸门对 1.0 仍未变。
  - Windows 默认工具链：`moon test --release --target native` 仍以 `0xc0000005` 崩溃（OPS-05，moonc rc1 外部缺陷）。
  - 固定 dev 工具链：`MOONBIT_INSTALL_DEV=1 /d/tmp/moon-dev/bin/moon.exe test --release --target native` 实测 **160/160 passed，exit 0**；本地 Windows release native 已验证（此前审计记 151/151，现测试集增长到 160）。
  - 注册表消费端 quickstart：临时模块 `moon add soehi/quiescent@0.9.2` 成功；按 README 在消费包 `moon.pkg` 引入 `"soehi/quiescent/src" @src`，用 `make_clause`/`literal`/`solve` 编译运行，UNSAT、`decisions=0 conflicts=1`。
  - 证书：Windows + gcc 构建的 `drat-trim` 本地矩阵实测 7/7 `s VERIFIED`（`SUMMARY: 7 passed, 0 failed, 5 skipped`）；命令：`PATH=<repo>/_build/graph-evidence/tools/drat-trim:$PATH python -I -B scripts/verify_certificates.py --checker drat-trim --matrix scripts/cert_matrix.json --workdir _build/graph-evidence/ADOPT-06/cert-drat-trim --keep`；日志：`_build/graph-evidence/ADOPT-06/cert-drat-trim.log`。
  - Release CI：tag `v0.9.2` 的 Release run `48213468926` success（37s）；main 上 CI / Certificates / DIMACS fuzz 最近一次均 success；API 与 Bench gate 工作流只由 `pull_request` 触发，main 无运行记录（不是失败）。
- 2026-12-09 发布 `0.9.2`，把 0.9.1 之后的求解性能工作交给用户：扁平 Int32 子句存储、学习库分族策略 + blocker 内联、确定性局部搜索预解。
- 公开 API 不变：`docs/api-baseline.txt` 仍为 157 行、57 个符号；默认参数不变，`--drup` 证书语义不变。
- 119 固定集在 `budget=100000`、`timeout=5s` 下 solved **35/119**（31 SAT / 4 UNSAT）、PAR-2 **854.79s**、`lost=0`、`timeout=0`，1.0 数值门槛已满足。
- 2026-12-12 N19 非证明路径电路预解采纳：XOR 组检测 + GF(2) RREF + 门解码 + 64 路位并行枚举（1s 墙钟上限，结构不成立或超时静默回退 CDCL）；`mdp-28-14-sat`（SAT，bench 463ms；5 次复跑 525–563ms）与 `mdp-28-16-sat`（SAT，310ms）关闭，solved 33→35，其余 117 例状态与 33 解基线完全一致。证据 `_build/graph-evidence/N19/full.json`。1.0 门槛（solved>=27、PAR-2<=928.98s、已解不回退）仍满足。
- 三目标测试 native 160、wasm-gc release 158、js 158 通过；POSIX 进程硬限制已在 Ubuntu/macOS CI 实测（timeout + tree-kill、Linux RLIMIT_AS、`--self-test`）。
- 1.0 仍不发布：剩余阻塞为 MoonBit 1.0 正式版、mooncakes `major > 0` 通道、OPS-05 Windows release 测试驱动崩溃（默认 stable 工具链崩溃；固定 dev 工具链本地 release native 160/160 通过，CI 亦全绿），见 [RELEASE-1.0-AUDIT.md](RELEASE-1.0-AUDIT.md) 第 7 节。
- `mdp-28-14-sat` 与 `mdp-28-16-sat` 已由 N19 位并行电路预解关闭，不再作为 N13 能力开放项追踪；不影响数值门槛。

以下 `0.9.1` 条目为历史发布记录，保留用于对照：

### v0.9.1 状态（2026-12-05）

- 2026-12-05 发布 `0.9.1` 补丁版，修复 `0.9.0` 发布产物 `--version` 自报 `quiescent 0.9.0-rc1` 的缺陷；`0.9.0` 已发布且不可覆盖，因此以新版本号修正，不改写 `0.9.0` 记录。
- CLI 版本改为单一常量 `QUIESCENT_VERSION`，`cmd/main/main_test.mbt` 读取 `moon.mod` 并断言 release 构建的版本行与之逐字一致；`release.yml` 冒烟 `dist/quiescent --version` 输出 `quiescent 0.9.1`。
- 不改变公开 API、求解行为、统计与证书语义；公开 API 基线仍为 157 行、57 个符号。
- 1.0 就绪性审计见 [RELEASE-1.0-AUDIT.md](RELEASE-1.0-AUDIT.md)：当前测试口径为 native debug 160、wasm-gc release 与 js 各 158（差异来自 `cmd/main/main_test.mbt` 的 CLI 版本同源回归仅 native 运行）；审计结论为 1.0 暂不可宣布，阻塞项与解除条件见该审计第 7 节。
- **1.0 放行决策（2026-12-06）**：工业求解能力必须追平 MiniSat22，不接受书面豁免。门槛固定为同一 119 实例、`budget=100000`、`timeout=5s` 下 **solved ≥ 27/119** 且 **PAR-2 ≤ 928.98s**，同时已解实例不得回退；未达到前不发布 1.0。
- **当前工业求解状态（2026-12-08，N12 采纳后）**：119 solved = **33/119**（29 SAT / 4 UNSAT），PAR-2 **873.99s**（采纳跑 873.85s；独立复跑 874.53s），`lost=0`、`timeout=0`。1.0 门槛的两项数值条件（solved>=27、PAR-2<=928.98s）已同时满足。`mdp-28-14-sat` 仍未解：5s 口径在 68–79k 冲突处 deadline 截止，60s 口径 100k 预算耗尽，50M 翻转的多种局部搜索变体仍停在 1 条未满足子句；作为 N13 能力开放项追踪，不改变数值门槛的达成。
- **N12 采纳（2026-12-08）**：确定性 probSAT 类局部搜索预解（固定 LCG、2M 翻转、deadline 约束、模型逐子句校验）把新增 7 例 320 变量随机 3-SAT 解出，solved 26→33、PAR-2 948.46→873.99s（采纳 873.85s）；预解固定开销约 1.4–2s，queen 最差 3913ms、余量 1087ms。
- **operator 对 N7 的门槛校准（2026-12-07）**：N7 节点采纳门槛改为 **solved>=26、lost=0、timeout=0**，且 native/wasm-gc/js 测试、DRUP/check_drup 与确定性检查通过，PAR-2 仅作为报告值；1.0 对外门槛原文不变（solved>=27 且 PAR-2<=928.98s，不接受书面豁免）。校准依据是固定 `2×timeout` 计分下界：26 解时未解 93 例已计 930s > 928.98s；27 解时未解 92 例计 920s，留给全部已解实例的墙钟和仅 8.98s，而基线 24 解已占 7.152s，新增三解（`countbitssrl016` 约 2.2s、`queen8-8-9` 约 2.5–4s、`mdp-28-14-sat` 至少 4s）必然超出，故原 27 与 928.98s 的组合不可达。差额由 N8 节点追踪。

以下 `0.9.0` 条目为历史发布记录，保留用于对照：

### v0.9.0 状态（2026-12-04）

- 2026-12-04 发布 `0.9.0` 稳定版，取代 `0.9.0-rc1`；公开 API 基线 157 行、57 个符号，仅新增可选参数与 setter，不修改既有签名。
- 相对 `0.9.0-rc1` 合入：学习库硬上限（`hard_max_learnts` / `--hard-max-learnts`）、搜索期 proof-safe inprocessing（默认关闭）、进程级资源包装 `scripts/run_with_limits.py`、工业 UNSAT 证书矩阵（12 个用例，internal 12/12、`drat-trim` 7/7）与 watch 表直接索引。
- watch 表直接索引是等价变换，固定预算吞吐在 3 个实例上提升 4.3–6.6%；119 实例仍为 22/119 solved，不声明求解能力提升。
- 测试 158 项在 native、wasm-gc release、js 三目标通过；`run_with_limits.py --self-test` Windows 实测通过。
- 1.0.0 暂不发布，等待 MoonBit 1.0 正式版与 OPS-05（`moonc` native release 测试驱动 `0xC0000005`）修复；PERF-05 / PERF-06 已纳入本版本，PERF-07 的大实例吞吐优化为 no-change。

以下 `0.9.0-rc1` 条目为历史发布记录，保留用于对照：

### v0.9.0-rc1 状态（2026-12-02）

- 2026-12-02 发布 `0.9.0-rc1` 预发布候选；功能面与 0.5.0 相同，公开 API 基线（155 行、55 个符号）不变。
- 候选汇总：确定性 EMA 活动度、统一证书矩阵（internal 9/9）、性能门禁（前 10 个本地实例）、119 个 SAT Competition 实例清单、API/文档覆盖 55/55、fuzz/确定性回归与 CI 工作流。
- 1.0.0 暂不发布，等待 MoonBit 1.0 正式版与 OPS-05（`moonc` native release 测试驱动 `0xC0000005`）修复；此前 `1.0.0-rc1` 被 mooncakes `major > 0` 平台闸门以 403 拒绝。
- PERF-05 / PERF-06 / PERF-07 未纳入本候选。

以下 0.4.0 工作区条目为历史快照，保留用于对照：

- 顺序 CDCL 内核：冲突分析、递归子句最小化、watched literals、VSIDS 二叉最大堆、LBD 窗口 + Luby 重启；
- 假设求解、非最小核心提取、极小核心收缩；
- 结构化 `ProofStep` 轨迹、流式 DRUP 证书、独立 Python 检查器与 CI 中的 `dratify` 验收；
- 冲突预算与墙钟上限，超时返回 `Unknown`；
- DIMACS 解析/输出、CNF 构建器、数独与 N 皇后编码、CLI 与 JSON 输出；
- `Solver` 增量 API：跨调用保留根层 trail、watch、学习子句、VSIDS 活动度与相位，每次调用撤销假设与非根层决策；
- proof-safe 根层预处理（线性单元传播），以及显式开启的有界 SSR / 变量消去与模型重建；
- 公开 SATLIB/DIMACS 实例的下载、SHA-256 固定与同机 MiniSat22 对照脚本；
- native / `wasm-gc` / `js` 三目标 CI 与基准脚本。

仍然存在的差距：

- 公开工业实例的报告只覆盖固定 50 个 SATLIB/DIMACS 文件与本机工具链；未接入 SAT Competition 大型赛道；
- 无 EMA 活动度、无常驻 inprocessing、无并行；
- 0.4.0 之前的已发布版本只有 0.1.x，没有可独立构建的 0.3.0，性能回归基线只能用当前 HEAD 对比；
- `max_learnts` 是精简目标而非硬内存上限：根层赋值的原因子句会被锁定。

## 2. 里程碑

### M1 · v0.3.0 —— 可嵌入

目标：让求解器能作为组件放进服务，多次调用之间不重复学习。

交付物：

- [x] `Solver` 增量 API 与学习库持久化；
- [x] 学习库条数目标（`max_learnts`）与 `clear_learnts`；
- [x] 根层 UNSAT 短路与 `is_known_unsat`；
- [x] 增量结果与一次性结果的随机差分测试；
- [x] 第三方 DRAT 检查器互操作验收：PyPI `dratify` 0.1.11 验证 `php_7_6`、带单元变体与 CI 证书步骤；
- [x] `INTEGRATION.md` 增量章节与 `ARCHITECTURE.md` 分层更新。

验收标准：

- `moon test --target native`、`--target wasm-gc`、`--target js` 全绿；
- 增量求解与一次性求解在随机 3-SAT 上结论一致，SAT 模型通过复核；
- 同一公式第二次求解结论不变，学习子句可复用；
- 第三方检查器接受证书（CI 中固定版本 `dratify`）。

### M2 · v0.4.0 —— 性能基线

目标：把"能嵌入"提升到"性能可解释、数据可复现"。

交付物：

- [x] 递归子句最小化（MiniSat `ccmin_mode=2`）：PHP(7,6) 冲突 834 → 641（-23%），PHP(8,7) 持平；
- [x] Glucose 风格 LBD 窗口重启，Luby 保留为兜底；实验中的“每 500 冲突强制根层重启”使 PHP(8,7) 冲突 8497 → 60192，已移除；
- [x] `scripts/bench_public.py`：同一机器上对照 MiniSat22（PySAT）；50 个公开实例结论全部一致；`scripts/bench_compare.py` 保留 Glucose3 / CaDiCaL 通道；
- [x] 公开基准集接入脚本：`scripts/fetch_public.py` 从 SATLIB 下载固定 50 个 DIMACS 文件；`scripts/fetch_industrial.py` 按 benchmark-database.de 实例 id 固定 52 个 SAT Competition 工业/应用赛道实例；两者都缓存到仓库外并记录 SHA-256，`scripts/bench_public.py` 做同机 MiniSat22 对照与 PAR-2/冲突/RSS 报告；
- [x] 基准报告 `docs/BENCHMARKS.md` 与 `docs/PUBLIC-BENCHMARKS.md` 记录实例、机器口径与确定性检查。

验收标准：

- 基准集 ≥ 50 个实例，记录 PAR-2、冲突数、峰值内存；
- 相同工具链与预算下重复运行 3 次，结论与统计一致；
- [x] 公开实例集报告 PAR-2、总冲突与峰值内存；与 MiniSat22 的差距如实记录：SATLIB 50 例全部一致（19/31），工业/应用 52 例中两边判定的 18 例全部一致，5 秒上限下 quiescent 17 SAT / 1 UNSAT / 33 UNKNOWN / 1 超时，PAR-2 总和 346.40 s vs MiniSat22 314.20 s。没有可构建的 0.3.0，版本间改进无法声称。

### M3 · v0.5.0 —— 预处理与资源边界

目标：缩小与工业求解器的差距，并把内存行为变成契约。

交付物：

- [x] 根层单元传播预处理，已接入 `solve_core`；
- [x] 纯文字消除模块（默认关闭，证书路径不启用）；
- [x] 有界 self-subsuming 与变量消去，显式开启（`bounded_preprocess`），带模型重建与差分测试；
- [x] 学习库 LBD 分档保留与条数精简目标（`max_learnts`，默认 20000）；
- [x] 真增量：跨 `solve` 保留根层 trail、watch、活动度与相位，调用间撤销假设；
- [x] 预处理统计并入公开 `Statistics`（`preprocessed_clauses`、`preprocessed_literals`、`eliminated_variables`）。

预处理接入方案（已实施）：

- 调用点：`solve_core` 完成归一化后、构建 watch 表前，调用 `preprocess_normalized`；`Deadline` 每约 1024 个工作单元检查，超时经 `PpDeadline` 转 `Unknown`。
- 变量空间：`max_var` 覆盖原公式、预处理赋值与假设变量，模型构建与 `validate_model` 才能覆盖全体。
- 根层种子：`assignments` 写入 `assign`/`levels=0`/`reasons=-1`，在进入搜索前压入 trail，`qhead` 置尾。
- 证书：预处理不额外补行；被化简子句可由检查器从原公式重现根层单元传播；直接判 UNSAT 时调用 `proof.unsat()`。带单元且发生学习库删除的 PHP(8,7) 变体已验证。
- 纯文字：只在独立预处理 API 中可开启，求解路径不启用，避免非蕴含赋值进入学习子句。
- 有界 SSR/BVE：只接入 `solve_without_proof(bounded_preprocess=true)`；不生成证书、不支持假设与增量。

验收标准：

- [x] 预处理在基准集上可量化减少变量与子句数，且不改变可满足性结论。50 个公开实例中 PARITY 家族触发根层化简（`par16-1` 移除 1466 条子句、3958 次文字出现），结论与 MiniSat22 全部一致；带单元变体（PHP(7,6)+unit、PHP(8,7)+unit）经 `check_drup.py` 与 `dratify` 验证；
- [x] 学习库条数目标在压力实例上生效：PHP(8,7) 限 100 时冲突 14909、证书与结论不变；真实瞬时峰值约 2479，作为契约如实报告；
- [x] 增量求解总冲突与墙钟低于每次重建：PHP 7/6 守卫载荷 7 轮，568 vs 2564 冲突、约 10.4 vs 47.7 ms 中位数，见 `docs/INCREMENTAL-BENCHMARK.md`。

### M4 · v1.0.0 —— API 冻结与发布

目标：第三方按文档即可完成集成与证书验证。

交付物：

- 公开 API 冻结，SemVer 承诺写入 README；
- [x] 完整基准报告与集成指南（`docs/BENCHMARKS.md`、两份公开实例报告、`docs/INTEGRATION.md`）；
- mooncakes 发布与版本 tag；
- 文档覆盖全部公开函数与错误路径。

验收标准：

- 新用户按 `docs/INTEGRATION.md` 在 10 分钟内完成一次求解与一次证书验证；
- 公开 API 列表与 `pkg.generated.mbti` 完全一致；
- 1.0 发布后 1.x 只做向后兼容变更。

## 3. 明确不做

- 并行求解（1.x 之前不进入路线图）；
- 与商业求解器的吞吐竞赛；
- LRAT / FRAT 证书（DRAT 满足当前验收需求）；
- GPU 或分布式求解。

## 4. 验收口径

- 每个里程碑结束时，`CHANGELOG.md` 记录变更，`docs/` 记录验收数据与复现命令。
- 未实际运行的检查不得写"通过"；只写"已验证"或"未验证"。
- 性能结论必须附带机器、工具链、实例集与命令，否则视为未验证。
