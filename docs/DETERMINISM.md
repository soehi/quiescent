# 确定性回归与验收

本文定义 quiescent 的确定性承诺、`scripts/check_determinism.py` 的比较口径、目标矩阵与失败判定。算法与内部不变量见 [arch.md](arch.md)，集成契约见 [INTEGRATION.md](INTEGRATION.md)。

## 1. 承诺范围

在以下条件全部相同时，求解结论、SAT 模型与 `Statistics` 必须逐字段一致：

- 同一 MoonBit 工具链版本与同一编译器提交（以 `moon version --all` 记录；CI 固定为 `setup-moonbit` 的 `1.0.0-rc1+3c0520448` dev 构建，见第 8 节）；
- 同一构建目标（native / wasm-gc / js）与同一构建模式（debug / release）；
- 同一输入文件（字节级相同）；
- 同一冲突预算 `budget`，以及同一组影响搜索路径的选项：`max_learnts`、`bounded_preprocess`；
- 同一进程内单线程顺序执行。

承诺的“一致”指：

- `result` 相同（`sat` / `unsat` / `unknown`）；
- SAT 时 `model` 的文字序列逐字相同（顺序与符号都相同）；
- UNKNOWN 时 `reason` 字符串相同；
- `stats` 中除环境相关字段外的全部数值相同；
- CLI 退出码相同（`10` SAT、`20` UNSAT、`1` UNKNOWN、`2` 参数/输入错误）。

本脚本与本文不改变求解器行为、不改变版本号，也不比较墙钟或内存数值。

## 2. 明确例外

以下内容**不在**确定性承诺内，脚本在比较前剔除：

| 类别 | 字段/现象 | 说明 |
| --- | --- | --- |
| 墙钟 | `wall_time_ms/s/us/ns`、`wall_ms/us/ns`、`elapsed_*`、`time_*`、`duration_*` | 取决于机器负载与 OS 调度 |
| 截止时间 | `deadline`、`deadline_ms/us/ns` | `--timeout-ms` 触发时机取决于机器速度，结果可为 UNKNOWN |
| 内存 | `peak_rss_kb`、`rss_kb`、`max_rss_kb`、`peak_memory_kb`、`memory_kb`、`memory`、`vm_hwm_kb` | 进程 RSS 受分配器、页缓存与 OS 影响 |
| 跨平台浮点 | `Double` 舍入差异 | 不同目标/CPU 的浮点结果不承诺逐位一致 |
| OS 调度 | 线程/进程调度 | 单线程求解不受影响，但计时类指标会漂移 |

当前 CLI `--json` 的实际结构（native release，`cmd/main/main.mbt`）为：

```text
{"result":"sat","model":[-1,2],"stats":{"decisions":...,"propagations":...,"conflicts":...,
 "restarts":...,"learnt_clauses":...,"deleted_clauses":...,"peak_learnt_clauses":...,
 "preprocessed_clauses":...,"preprocessed_literals":...,"eliminated_variables":...},
 "peak_rss_kb":7376}
```

- 顶层 `peak_rss_kb` 是 RSS，脚本显式剔除，并在输出的 `excluded:` 行标注 `peak_rss_kb [memory/RSS]`。
- 当前 `stats` 内没有内存字段；若后续版本在 `stats` 中加入上表任一键，脚本会同样剔除，并在输出中增加
  `note: stats memory fields were explicitly removed before comparison`，同时在 `--json` 汇总的
  `stats_memory_fields_excluded` 中列出实际路径。
- `result` / `model` / `reason` / 其余 `stats` 字段全部参与比较，不做数值容差。

## 3. 脚本用法

```bash
moon build --target native --release
python -I -B scripts/check_determinism.py \
  --runs 3 \
  --instance examples/formula_sat.cnf \
  --instance examples/bench/php_7_6.cnf
```

参数：

| 参数 | 默认 | 语义 |
| --- | --- | --- |
| `--instance CNF` | 必填，可重复 | 待测 DIMACS；相对路径按调用时的当前目录解析后传给 CLI |
| `--runs N` | `3` | 每个实例重复运行次数；`N=1` 时只记录不比较 |
| `--budget N` | CLI 默认 `100000` | 透传为 `solve --budget N` |
| `--timeout SEC` | 无 | 单次子进程墙钟上限，用于防挂起；**不会**透传为求解器 `--timeout-ms`（截止时间会破坏确定性） |
| `--cli PATH` | 自动定位 | 默认 `_build/native/release/build/cmd/main/{main.exe,main}`；`.py` 路径用当前解释器启动，便于负向测试 |
| `--target TARGET` | 不运行 | 可重复；`native` / `wasm-gc` / `js`。选择后额外执行对应 `moon test` |
| `--json` | 关闭 | 输出单个 JSON 汇总对象，包含每个实例的比较字段、剔除字段、不一致明细与目标矩阵结果 |

省略 `--cli` 时，脚本只接受 native release CLI。`cmd/main` 仅提供 native 目标，因此“逐次重复比对”只针对 native CLI；跨目标一致性由目标矩阵中的测试套件在各目标上执行同一组断言来覆盖。

成功时人类可读输出包含每个实例的 `3/3 一致 (3/3 consistent, ...)` 行；失败时逐条列出 `run 1 vs run N: 字段 值 != 值`。

## 4. 目标矩阵

脚本对每个 `--target` 实际执行并记录退出码与末尾关键输出：

| 目标 | 命令 | 前提 |
| --- | --- | --- |
| native | `moon test --target native` | 与 CI 一致；不使用 `--release`，规避 Windows release 测试驱动的工具链缺陷 |
| wasm-gc | `moon test --target wasm-gc --release` | 与 CI 一致，使用 release 模式 |
| js | `moon test --target js` | 需要 PATH 中有 `node`；缺失时脚本如实标记 `environment-missing` 并退出 1，不记为通过 |

任一目标命令退出码非 0、超时或运行时缺失，脚本都会使整体退出 1。脚本不会把未运行的目标写成通过。

## 5. 验收命令

在仓库根目录执行：

```bash
moon build --target native --release
python -I -B scripts/check_determinism.py --runs 3 \
  --instance examples/formula_sat.cnf \
  --instance examples/bench/php_7_6.cnf
```

预期退出码 `0`，且输出包含：

```text
[OK] .../examples/formula_sat.cnf: 3/3 一致 (3/3 consistent, exit=10, result=sat)
[OK] .../examples/bench/php_7_6.cnf: 3/3 一致 (3/3 consistent, exit=20, result=unsat)
RESULT: deterministic
```

目标矩阵（可分别执行，避免一次运行时间过长）：

```bash
python -I -B scripts/check_determinism.py --runs 3 \
  --instance examples/formula_sat.cnf --instance examples/bench/php_7_6.cnf \
  --target native

python -I -B scripts/check_determinism.py --runs 3 \
  --instance examples/formula_sat.cnf --instance examples/bench/php_7_6.cnf \
  --target native --target wasm-gc

python -I -B scripts/check_determinism.py --runs 3 \
  --instance examples/formula_sat.cnf --instance examples/bench/php_7_6.cnf \
  --target js
```

UNKNOWN 路径同样可验收：`--budget 0` 下 `php_7_6.cnf` 应稳定返回 `result=unknown` 且 `reason` 一致。

## 6. 失败判定与退出码

| 情况 | 退出码 |
| --- | --- |
| 所有实例在全部重复运行中退出码、`result`、`model`、`reason`、`stats`（剔除后）一致，且所选目标测试全部通过 | `0` |
| 任一实例的任一比较字段不一致、某次运行无 JSON 输出、运行超时 | `1` |
| 任一 `--target` 的 `moon test` 退出非 0、超时、`node`/`moon` 缺失 | `1` |
| CLI 不存在、实例文件缺失、参数非法（如 `--runs 0`） | `2` |

负向自验（不修改仓库源码）：在系统临时目录放置 `.py` 包装脚本，仅第一次调用时把 `model` 的某个文字取反或把 `stats.decisions` 加一，再通过 `--cli <wrapper.py>` 运行；比较器应输出
`run 1 vs run 2: model ... != ...` 或 `run 1 vs run 2: stats.decisions ... != ...`，并退出 `1`。

## 7. 适用边界

- 本检查在同一台机器上验证“同工具链、同目标、同输入、同预算”的可复现性；不证明跨机器或跨编译器版本一致。
- `budget` 是确定性上限；`--timeout-ms` 基于单调时钟，截止时间触发与否取决于机器速度，因此不作为确定性验收选项。
- stable rc1（moonc `v1.0.0-rc1+3c0520448`）在 Windows 上的 `moon test --release --target native` 会因 native release 测试驱动缺陷以 `0xC0000005` 退出；CI 与 release native 验收固定使用同一提交的 dev 构建（见第 8 节），本脚本的 native 目标仍固定为非 release 模式。
- 结果与统计的语义、预算/超时契约见 [INTEGRATION.md](INTEGRATION.md)，内部不变量见 [arch.md](arch.md)。

## 8. 工具链固定与 release native 验收

### 8.1 固定版本

CI 与本地 release native 验收固定使用以下构建，不使用 `latest`：

| 组件 | 版本字符串 |
| --- | --- |
| moon | `0.1.20261126 (ccd306a 2026-11-26)` |
| moonc | `v1.0.0-rc1+3c0520448-dev (2026-11-26)` |
| moonrun | `0.1.20261126 (ccd306a 2026-11-26)` |
| core | `1.0.0-rc1+3c0520448` |

`setup-moonbit` 的 `version` 与 `core-version` 均固定为 `1.0.0-rc1+3c0520448`，并设置 `MOONBIT_INSTALL_DEV=1` 选择同版本的 `-dev` 归档：

- Windows：`https://cli.moonbitlang.com/binaries/1.0.0-rc1+3c0520448/moonbit-windows-x86_64-dev.zip`
- Linux：`https://cli.moonbitlang.com/binaries/1.0.0-rc1+3c0520448/moonbit-linux-x86_64-dev.tar.gz`
- macOS（arm64）：`https://cli.moonbitlang.com/binaries/1.0.0-rc1+3c0520448/moonbit-darwin-aarch64-dev.tar.gz`
- core：`https://cli.moonbitlang.com/cores/core-1.0.0-rc1+3c0520448.zip`（Windows）或 `.tar.gz`（Linux/macOS）

三个工具链归档与 core 归档均已在上述固定路径探测为 HTTP 200。CI 的 “Show toolchain versions” 步骤要求 `moon version --all` 输出包含 `v1.0.0-rc1+3c0520448-dev`，否则 workflow 直接失败，不会静默回退到 `latest`。

### 8.2 缺陷与证据

stable rc1 在 Windows 上生成 native release 测试驱动时产生 30 条 C4047 类型不匹配告警；`_build/native/release/test/src/src.blackbox_test.exe` 以 `0xC0000005` 退出。加入 `--no-parallelize` 仍崩溃，单文件过滤无测试入口，whitebox 驱动在 `parse_args` 直接 panic。生成驱动位于 `_build/native/release/test/src/__generated_driver_for_blackbox_test.mbt`；未修改任何 `__generated_driver_*` 文件，也不把生成文件作为长期修复。

同一提交的 dev 构建无 C4047 告警，隔离工具链上的验收命令真实通过：

```text
Total tests: 151, passed: 151, failed: 0.
EXIT=0
```

- 未删除、跳过或改写任何测试；`src/*_test.mbt`、`src/*_wbtest.mbt` 未改动。
- 未修改运行时、公开 API、版本号或 `moon.mod` 项目版本。
- 本地未升级全局 `~/.moon`；验收在隔离 `MOON_HOME` 中执行。
- 原始日志：`_build/graph-evidence/OPS-05/acceptance-dev-toolchain.log`、`probe-moonc-dev.log`、`repro-default.log`、`toolchain.txt`。
