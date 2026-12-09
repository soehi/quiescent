# Changelog

本项目遵循[语义化版本](https://semver.org/lang/zh-CN/)。

## [0.9.2] - 2026-12-09

`0.9.2` 把 0.9.1 之后已合入 main 的求解性能工作发布给用户。公开 API 与 API 基线不变（157 行、57 个符号），默认参数不变；变化集中在内部存储、传播热路径、学习库策略与可选预解。

### 性能

- **扁平 Int32 子句存储**：内部 `Array[Clause]` 改为 `ClauseStore`，文字连续存放于 `literals`，以 `offsets`/`lengths` 定位；传播不再经过 `Clause`/`Literal` 对象层。固定预算 7 例 A/B 冲突数逐值一致、墙钟中位数改善 68.47%；119 实例 solved 22→24（新增 `AProVE09-05`、`AProVE09-07`，无退化），PAR-2 980.13→958.44s。
- **学习库分族策略 + blocker 内联**：按原始子句数分流学习库裁剪策略，watch 表项带 blocker code，blk 为真时跳过子句读取；精简线性选择与更密的截止检查。119 solved 24→26（新增 `countbitssrl016`、`queen8-8-9`，无退化）。
- **确定性局部搜索预解（默认启用）**：`solve_without_proof` 在 `budget > 0` 时先用固定 LCG、200 万翻转预算的 WalkSAT 类预解，仅对 `max_var <= 1024`、原始子句 `<= 20000` 的公式启用；命中后由 `local_model_satisfies` 对原始子句逐条校验，失败即落回 CDCL。预解受同一 deadline 约束（入口一次、每 4096 次翻转一次），不计入冲突预算。119 solved 26→33（新增 7 例 320 变量随机 3-SAT，无退化、`timeout=0`），PAR-2 948.46→873.99s。
- **不采纳的候选**：专用二元 BCP、文字频次相位初始化、二元蕴含学习子句最小化、mdp 根层失败文字探测、递归子句最小化与动态 LBD 均按契约回退，证据与 no-change 结论保留在 `docs/BENCHMARKS.md` 第 21、23、24、25 节。

### 验证与运维

- POSIX 进程硬限制进入 CI：Ubuntu 与 macOS runner 上执行 `run_with_limits.py` 的 timeout + tree-kill、Linux RLIMIT_AS 内存硬限与 `--self-test`，Linux 全量硬门控（timeout/memory/passthrough/tree-kill），macOS 仅按文档化的 Darwin 无 RLIMIT_AS 限制放行。
- 119 实例固定集在 `budget=100000`、`timeout=5s` 下 solved **33/119**（29 SAT / 4 UNSAT）、PAR-2 **873.99s**、`lost=0`、`timeout=0`；数据与命令见 `docs/RELEASE-1.0-AUDIT.md` 的 C15。
- 三目标测试 native 160、wasm-gc release 158、js 158 通过；`check_drup.py`、`drat-trim` 证书矩阵与 `check_determinism.py --runs 3` 通过。

### 兼容性

- 公开 API 不变：`docs/api-baseline.txt` 仍为 157 行、57 个符号；未新增、删除或修改公开签名。
- 默认行为变化仅限求解结果更快、在 5 秒口径下多解出实例；同一工具链、输入与预算下仍确定性一致，`--drup` 证书仍由独立检查器验证。
- `0.9.2` 与 `0.9.1` 可直接替换安装；回退可用 `soehi/quiescent@0.9.1`。

### 已知限制

- OPS-05：`moonc v1.0.0-rc1+3c0520448` 的 `Array[String].join` 在 native release 下崩溃，`moon test --release --target native` 在 Windows 以 `0xC0000005` 退出；属编译器外部阻塞，release CLI 不受影响。
- `mdp-28-14-sat` 仍未解：5s 口径在 68–79k 冲突处截止，60s 口径 100k 预算耗尽；作为能力开放项追踪，不影响 1.0 数值门槛。
- 1.0.0 仍未发布：等待 MoonBit 1.0 正式版、mooncakes `major > 0` 通道与 OPS-05 修复。

## [0.9.1] - 2026-12-05

`0.9.1` 是修复 `0.9.0` 发布产物自报版本错误的补丁发布。`0.9.0` 已发布到 mooncakes 且**不可覆盖**（注册表不允许同版本重发），因此只能以新版本号修正，不改写 `0.9.0` 的历史条目与日期。

### 修复

- **CLI `--version` 自报版本错误**：`0.9.0` 的源码与发布产物都把 `--version` 输出固定为 `quiescent 0.9.0-rc1`（`cmd/main/main.mbt` 硬编码了候选版本字符串），与 `moon.mod` 的 `version = "0.9.0"` 不一致。现在版本只来自单一常量 `QUIESCENT_VERSION`，`--version` / `-V` / `version` 输出 `quiescent 0.9.1`；其他命令的解析、输出与退出码不变。
- **同源回归测试**：新增 `cmd/main/main_test.mbt`，从仓库 `moon.mod` 解析 `version`，断言 release 构建实际打印的版本行（`quiescent <version>`，含结尾换行）与 `moon.mod` 逐字一致；`release.yml` 的 `dist/quiescent --version` 冒烟输出同样被该断言约束，版本漂移会让测试失败。

### 兼容性

- 只改变 `--version` 的版本字符串与当前版本文档引用；不改变求解行为、公开 API、统计、证书语义与 CLI 退出码，`docs/api-baseline.txt` 不变。
- `0.9.1` 与 `0.9.0` 的库接口完全相同，可直接替换安装。
- 安装：`moon add soehi/quiescent@0.9.1`；回退仍可用 `soehi/quiescent@0.9.0`。

## [0.9.0] - 2026-12-04

v0.9.0 是 1.0.0 之前的最后一个稳定 0.x 版本，也是 `0.9.0-rc1` 之后的正式发布。相比 `0.9.0-rc1`，本版合入学习库硬上限、搜索期 proof-safe 化简、进程级资源包装、工业 UNSAT 证书矩阵与 watch 表直接索引，并补齐相应文档与 CI。公开 API 只有新增的可选参数与 setter，不删除或修改既有签名；默认求解行为、统计与证书语义不变。

### 新增

- 学习库硬上限：`solve` / `solve_without_proof` / `solve_with_drup` 新增可选 `hard_max_learnts? : Int32 = 0`，新增 `Solver::set_hard_max_learnts(cap)`，CLI 新增 `--hard-max-learnts N`。`0` 关闭并逐字节保持现有行为；正数表示存活学习子句（含锁定/单元/二值子句）硬上限，加入新学习子句前先精简，仍达到上限则返回 `Unknown("学习库硬上限 N 已到达")` 且不加入该子句。负数在库层抛 `ParseError`，CLI 退出 `2`。软目标 `max_learnts` 语义不变。
- 搜索期 proof-safe 化简（默认关闭）：`solve` / `solve_with_assumptions` / `solve_without_proof` / `solve_with_drup` 新增可选 `inprocessing? : Bool = false`，新增 `Solver::set_inprocessing(enable)`，CLI 新增 `--inprocessing`。启用时在决策层 0 每 1000 次冲突及增量调用回到根层后，仅对学习子句区执行重复文字去重、删除重言式、删除被根层真值文字满足且未被原因链锁定的子句；不新增非重言子句，也不改变非重言子句的文字集合（仅移除重复出现的文字），不做 RAT/DRAT-UP，不修改原句区与赋值/层级/原因链。删除时同步压缩 `clauses`/`lbds`、重映射 watch 与原因下标并递减存活学习计数，DRUP 路径输出删除行。默认 `false` 时结论、统计与证明输出与既有路径逐字段一致。实测该 pass 不降低冲突数，采样 UNKNOWN 实例仍为 UNKNOWN。
- 进程级硬资源包装：新增 `scripts/run_with_limits.py`，在 CLI 外强制约束整棵进程树的墙钟与内存。`--timeout-ms N`（`0` 关闭）、`--max-rss-kb N`（`0` 关闭）、`--json`、`--self-test`，`--` 之后为子命令。Windows 使用 Job Object（`ProcessMemoryLimit` + `JobMemoryLimit`、`KILL_ON_JOB_CLOSE`、`TerminateJobObject`）；POSIX 使用 `setsid` + `RLIMIT_AS` + `killpg`。退出码 `124` 表示墙钟到期、`137` 表示内存限制触发，其他透传子进程退出码，参数/环境错误为 `2`；这些退出码与求解器 `0/1/2/10/20` 契约分离，不会被误报为求解结论。`--self-test` 覆盖超时、内存、退出码透传与整棵树清理（Windows 实测 5/5；POSIX 分支按源码审查，未在本机实测）。
- watch 表直接索引：`SearchState.watches` 从 `HashMap[Int32, Array[Int32]]` 改为按 `lit_code = variable * 2 + negated` 直接索引的 `WatchTable`（`Array[Array[Int32]?]`，空槽为 `None`，按需扩容）。watch 列表顺序、子句下标、trail 与传播顺序不变，因此结果、模型、全部统计字段、UNKNOWN reason 与 DRUP 输出逐字节一致；默认 A/B 6/6、158 项测试与 `php_8_7` 默认/inprocessing 证书 SHA 均与优化前相同。固定预算吞吐在 `php_8_7`、`20180321`、`9dlx` 上提升 4.3–6.6%，冲突数不变。119 实例全量仍为 22 solved，PAR-2 差值不归因于本优化。

### 证书与验收

- 工业 UNSAT 证书矩阵：`scripts/cert_matrix.json` 从 9 个用例扩展到 12 个，加入 119 报告中的 3 个 UNSAT 实例（`hwmcc10-timeframe-expansion-k45-bc57sensorsp1-tseitin`、`Steiner-9-5-bce`、`Break_unsat_04_03.xml`），记录 `gbd_id`、`path`、`sha256`、`bytes`、`expected=unsat` 与 `internal+drat-trim`。`scripts/verify_certificates.py` 新增 `--cache`，求解前强制校验文件存在、字节数与 SHA-256，缺失或不匹配退出 `2`，不静默跳过；`scripts/fetch_industrial.py` 新增可重复 `--gbd-id`。CI 的 `certificates.yml` 增加工业 UNSAT 作业，分别用 internal 与 `drat-trim` 校验，任一步失败即失败。实测 internal 12/12、`drat-trim` 7/7 通过。
- 119 实例报告：新增 `scripts/run_119_report.py` 与 `docs/PUBLIC-BENCHMARKS-INDUSTRIAL-119.md`，按 `v0.9.0-rc1` 固定标签校验 119 个实例，记录 19 SAT / 3 UNSAT / 96 UNKNOWN / 1 watchdog 与 PAR-2 口径。

### 文档

- 同步 `docs/API.md`（57 个公开符号）、`docs/api-baseline.txt`（157 行）、`docs/api-coverage.md`（57/57）、`docs/INTEGRATION.md`、`docs/arch.md`、`ARCHITECTURE.md`、`docs/ERRORS.md` 与 `docs/CERTIFICATES.md` 的 inprocessing 安全边界、进程资源包装退出码与 watch 表说明。

### 兼容性

- 公开 API 仅新增可选的 `hard_max_learnts~` / `inprocessing~` 参数与 `Solver::set_hard_max_learnts` / `Solver::set_inprocessing`；`docs/api-baseline.txt` 从 0.5.0 的 155 行/55 个符号增至 157 行/57 个符号，不删除或修改既有公开签名。
- 默认行为不变：`hard_max_learnts=0` 关闭硬上限、`inprocessing=false` 关闭搜索期化简、`ema_alpha=0.0` 走原 VSIDS 路径；restart 间隔、LBD 窗口、`max_learnts=20000` 与预处理默认值均未调整。watch 表直接从索引是等价变换，默认路径的结论、统计与 DRUP 输出逐字节一致。
- 测试数从 0.9.0-rc1 的 141 增至 158，native、wasm-gc release、js 三目标通过；`scripts/run_with_limits.py --self-test` 在 Windows 实测通过。

### 已知限制

- OPS-05：`moonc v1.0.0-rc1+3c0520448` 的 core `Array[String][:].join` 在 native release 下遇到单元素数组会崩溃，`moon test --release --target native` 的测试驱动以 `0xC0000005` 退出。属编译器/标准库外部阻塞，release CLI 与可执行程序不受影响。
- PERF-05 / PERF-06 已纳入本版本（分别为搜索期 proof-safe inprocessing 与学习库硬上限）；PERF-07 的大实例吞吐优化为 no-change；PERF-09 只合入 watch 表直接索引，119 实例 solved 仍为 22/119，不声明求解能力提升。
- 搜索期 inprocessing 只删除永久满足或重言的学习子句，实测不降低冲突数，也不改变 UNKNOWN 判定。
- 1.0.0 不随本版本发布；等待 MoonBit 1.0 正式版与 OPS-05 修复。此前 `1.0.0-rc1` 被 mooncakes 的 `major > 0` 平台闸门以 403 拒绝，因此 1.0 之前的最后一个版本取 `0.9.0`。

## [0.9.0-rc1] - 2026-12-02

v0.9.0 的预发布候选（release candidate）。功能面与 0.5.0 相同，不新增或修改公开 API，求解行为与统计不变；本条目汇总自 0.5.0 起已合入的能力，并如实列出尚存的阻塞项。

### 汇总能力

- 确定性 EMA 活动度：`solve` / `solve_without_proof` / `solve_with_drup` 的可选 `ema_alpha?` 与 `Solver::set_ema_alpha`，默认 `0.0` 走原 VSIDS 路径；CLI `--ema` / `--ema-alpha`。不设为默认，也不声明普遍收益。
- 统一 UNSAT 证书矩阵：`scripts/cert_matrix.json` 覆盖 9 个用例（4 正向 + 5 负向），internal 检查器 9/9、`drat-trim` 4/4 正向用例；负向覆盖有界预处理拒绝、预算/墙钟耗尽、SAT 无证书与伪造/截断证书拒绝。
- 性能门禁：`scripts/bench_gate.py` 按实例比较结论与冲突数，默认容差 5%，基线 `docs/bench-baseline.json` 固定 102 条记录（本地 50 + 公开 52），CI 对稳定顺序前 10 个本地实例运行门禁。
- 119 个 SAT Competition 2005–2024 实例清单（`scripts/sat_competition_manifest.json`，52 个 2005–2011 工业/应用赛道 + 67 个 2018–2024 主赛道，逐实例 SHA-256），`scripts/bench_public.py` 分层报告 PAR-2。
- API 与文档覆盖：`docs/api-baseline.txt` 155 行、55 个公开符号，`docs/API.md` 逐符号覆盖，`docs/api-coverage.md` 保持 55/55；`scripts/check_docs_coverage.py` 检查缺节。
- CI：`ci.yml`、`certificates.yml`、`bench.yml`、`api.yml`、`fuzz.yml`、tag 触发的 `release.yml`；`scripts/quickstart.sh` 提供端到端安装演练并断言 `elapsed_s < 600`。
- 正确性：141 项测试，native、wasm-gc release、js 三目标通过；确定性检查覆盖重复运行与三目标输出，fuzz 使用固定种子。

### 已知限制

- OPS-05：`moonc v1.0.0-rc1+3c0520448` 的 core `Array[String][:].join` 在 native release 下遇到单元素数组会崩溃，`moon test --release --target native` 的测试驱动以 `0xC0000005` 退出。属编译器/标准库外部阻塞，release CLI 与可执行程序不受影响。
- PERF-05 / PERF-06 / PERF-07 未纳入本候选，性能结论仍以已记录的实例、机器与工具链口径为准。
- 1.0.0 不随本候选发布；等待 MoonBit 1.0 正式版与 OPS-05 修复。此前 1.0.0-rc1 被 mooncakes 的 `major > 0` 平台闸门以 403 拒绝，因此候选版本号取 `0.9.0-rc1`。
- `0.9.0-rc1` 尚未发布到 mooncakes：两个 quickstart 脚本的默认版本已指向它，发布前本地验证需显式传 `QUIESCENT_VERSION=0.5.0`。

## [0.5.0] - 2026-12-02

### 新增与改进

- 新增可选确定性 EMA 活动度：`solve` / `solve_without_proof` / `solve_with_drup` 增加 `ema_alpha? : Double = 0.0`，新增 `Solver::set_ema_alpha`；`0 < alpha <= 1` 时冲突登记变量按 `(1 - alpha) * activity + alpha` 更新，默认 `0.0` 完全走原 VSIDS 路径，统计逐字段不变。非法 alpha（负数、大于 1、NaN）抛出 `ParseError`。CLI 新增 `--ema`（默认 alpha `0.1`）与 `--ema-alpha FLOAT`（`0 < FLOAT <= 1`，隐含 `--ema`），可与 `--json` / `--proof` / `--drup` 组合；非法值退出码 `2`。`--drup` 路径同样接收 EMA 系数，输出证书仍由 `scripts/check_drup.py` 验证。固定小集 A/B 显示 EMA 在 PHP(7,6) 把冲突从 641 降到 621/450、在 PHP(8,7) 从 8497 降到 1557/774，但在 `bf0432-007` 上略有上升，因此不设为默认，也不声明普遍收益；原始记录见 `docs/BENCHMARKS.md` 第 9 节。
- 新增统一 UNSAT 证书矩阵与验证入口：`scripts/cert_matrix.json` 覆盖 9 个用例（4 个正向 + 5 个负向），`scripts/verify_certificates.py` 按 `checkers` 字段过滤并支持 internal / dratify / drat-trim；新增 `.github/workflows/certificates.yml`，固定 `drat-trim` commit `2e3b2dc0ecf938addbd779d42877b6ed69d9a985`，internal 9/9、drat-trim 4/4 正向用例；负向覆盖 `--bounded-preprocess` 拒绝、预算/墙钟耗尽、SAT 无证书与伪造/截断证书拒绝。
- 新增性能门禁：`scripts/bench_gate.py` 按实例比较结论与冲突数，容差默认 5%，拒绝 NaN/Inf 容差；`docs/bench-baseline.json` 固定 102 条记录（本地 50 + 公开 52），新增 `.github/workflows/bench.yml` 在 PR 上对稳定顺序前 10 个本地实例运行门禁并输出逐实例墙钟。2026-12-02 的完整本地 50 实例门禁为 50/50 unchanged、退出 0；restart=200 候选在 11/50 实例上冲突回归超过 5%，因此默认配置（restart 100、LBD 窗口 50、`max_learnts=20000`、EMA 0）保持不变。
- 固定 119 个 SAT Competition 2005–2024 实例（52 个 2005–2011 工业/应用赛道 + 67 个 2018–2024 主赛道）：新增 `scripts/sat_competition_manifest.json`（`instance_count: 119`，逐实例 SHA-256 与压缩包校验）与分层 `scripts/bench_public.py`；支持 `--track` / `--year` / `--limit` / `--self-test`，输出 PAR-2 聚合、按赛道 Markdown 与 JSON 报告，UNKNOWN/超时行不剔除。本地缓存中可用的 52 个旧工业实例纳入门禁基线。
- 新增确定性与 fuzz 回归：`scripts/check_determinism.py` 对重复运行与 native / wasm-gc / js 输出做逐字段比较，明确剔除墙钟、RSS 与跨平台浮点；`scripts/fuzz_dimacs.py` 增加固定种子 DIMACS 模糊测试（CI 500 次、seed `20261202`），并拒绝逃逸仓库的语料符号链接；新增 CLI 错误分类与退出码测试。
- API 文档与覆盖门禁：`docs/API.md` 逐符号覆盖 55 个公开符号，`docs/api-coverage.md` 由 `scripts/api_test_coverage.py` 生成并保持 55/55；`scripts/check_docs_coverage.py` 检查文档缺节；新增 `.github/workflows/api.yml` 与 `.github/workflows/fuzz.yml`。
- CI 与发布流水线：新增 tag 触发的 `.github/workflows/release.yml`（校验 tag 与 `moon.mod` 版本一致、构建 native/wasm-gc、生成 `SHA256SUMS` 与 tarball）、`certificates.yml`、`bench.yml`、`api.yml`、`fuzz.yml`；`scripts/quickstart.sh` 提供 10 分钟端到端演练（空目录消费项目、SAT/UNSAT、DRUP 独立验收、`elapsed_s < 600` 断言），`scripts/quickstart_consumer.sh` 改为可重复执行并在失败时输出命令与 stdout/stderr。

### 兼容性

- 公开 API 仅新增可选的 `ema_alpha~` 参数与 `Solver::set_ema_alpha`，`docs/api-baseline.txt` 已包含这些符号；0.5.0 不再改动 API 基线，不删除或修改既有公开签名。
- 默认行为不变：`ema_alpha=0.0` 走原 VSIDS 路径；restart 间隔、LBD 窗口、`max_learnts=20000` 与预处理默认值均未调整。
- 测试数从 120 增至 141，native、wasm-gc release、js 三目标通过；已知工具链缺陷（`Array[String][:].join` 在 native release 下对单元素数组崩溃，导致 `moon test --release --target native` 测试驱动 `0xC0000005`）仍存在，release CLI 与可执行程序不受影响。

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
