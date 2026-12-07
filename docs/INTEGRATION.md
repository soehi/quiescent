# 集成指南

本文面向把 quiescent 当作组件嵌入服务的开发者，说明集成流程、失败语义、超时、证书验收与部署检查清单。逐符号签名、参数、错误语义与最小示例见 [API 参考](API.md)；算法与内部结构见 [ARCHITECTURE](../ARCHITECTURE.md)，可复现输出见 [DEMO](DEMO.md)。

**10 分钟集成演练**：在仓库根目录运行 `bash scripts/quickstart.sh`，脚本会从空目录创建 MoonBit 消费项目、从 mooncakes 安装 `soehi/quiescent@0.9.1`、完成一次 SAT 与一次 UNSAT 求解，并用 `solve_with_drup` 生成 DRUP 证书交给 `scripts/check_drup.py` 独立验证，最后打印 `elapsed_s` 并断言小于 600。前置条件：PATH 中有 `moon`（MoonBit CLI）与 `python`（3.x），可执行 `bash`（Windows 用 Git Bash），首次运行需要能访问 mooncakes registry；支持 `QUIESCENT_VERSION`、`QUIESCENT_CONSUMER_DIR`、`QUIESCENT_MOON_HOME` 与 `TMPDIR` 覆盖默认行为。

## 1. 适用场景

适合：

- 配置、选配、规则系统上线前的可满足性检查；
- 需要把“无解”结论交给第三方独立复核的场景；
- 教学、研究、约束原型，以及希望零第三方运行时依赖的嵌入方。

不适合直接宣称工业级吞吐：公开实例上的同机对照与限制见 `docs/PUBLIC-BENCHMARKS.md`，求解器单线程，未实现并行与常驻 inprocessing。

## 2. 安装与最小集成

```bash
moon add soehi/quiescent@0.9.1
```

`0.9.1` 是当前发布版本；需要回退时可安装历史 `0.5.0` 或 `0.9.0-rc1`，即 `moon add soehi/quiescent@0.5.0`，或通过 `QUIESCENT_VERSION=0.5.0` 运行 quickstart。

库入口在 `soehi/quiescent/src`。以 DIMACS 字符串为例：

```moonbit
///|
fn check(config_cnf : String) -> Unit raise {
  let clauses = @src.parse_dimacs(config_cnf)
  let deadline = @src.make_deadline(milliseconds=50)
  let (result, stats) = @src.solve_without_proof(
    clauses,
    budget=100_000,
    deadline=Some(deadline),
  )
  match result {
    @src.Sat(model) =>
      if @src.satisfies(clauses, model) {
        println("SAT: \{model.length()} assignments")
      } else {
        // 求解器返回的模型未通过本地复核，按内部错误处理。
        raise Failure("model check failed")
      }
    @src.Unsat => println("UNSAT after \{stats.conflicts} conflicts")
    @src.Unknown(reason) => println("UNKNOWN: \{reason}")
  }
}
```

`clauses` 必须只含原始子句；`learnt=true` 的输入会被拒绝。变量编号从 1 开始。

干净消费项目的完整演练见 `bash scripts/quickstart.sh`（[脚本](../scripts/quickstart.sh)，含 SAT/UNSAT、DRUP 证书独立验收与 10 分钟耗时断言）；仅 SAT/UNSAT 的轻量版本见 [scripts/quickstart_consumer.sh](../scripts/quickstart_consumer.sh)。

## 3. 结果与错误契约

完整的结果枚举、`ParseError` / `Failure` / `Unknown` 语义、SAT 模型复核、UNSAT 证书与 CLI 退出码映射见 [API 参考](API.md) 第 2 节。集成侧需要保证：

- `Sat(model)` 在返回给上游前用 `satisfies` 复核；
- 需要第三方证据的 `Unsat` 走 `solve_with_drup`，只有返回 `Unsat` 的输出才是完整证书；
- `Unknown(reason)` 按预算或墙钟耗尽处理，可增大预算/时限重试，或按失败处理；
- `ParseError` 视为调用方输入问题，其他 `Failure` 视为 I/O 或环境错误；CLI 统一映射为退出码 `2`。

CLI 退出码：`0` 帮助/版本/编码成功，`10` SAT，`20` UNSAT，`1` Unknown，`2` 参数、输入或 I/O 错误。

## 4. 超时与预算

- `budget` 以冲突次数计量，是确定性上限。相同工具链与输入下结果可复现。
- `Deadline` 以单调时钟计量，单位毫秒；设置后结果取决于机器速度。
- 检查按冲突数（首次冲突后每 256 次）与决策数（每 4096 次）节流，因此不是硬实时保证；根层已经证明的冲突或已经找到的模型仍会返回确定结果。
- `solve_with_deadline` 从函数进入时开始计时；需要覆盖输入读取与解析时，先创建 `make_deadline`，再把 `deadline~` 传给求解入口。CLI 的 `--timeout-ms` 即采用后者。
- `--drup` 超时时 stdout 是不完整证书，**不得**作为 UNSAT 证据保存；只有退出码 `20` 且检查器通过时才有效。

建议服务端同时设置墙钟上限与冲突预算：前者保护延迟，后者限制单次请求的计算量并保留可复现性。

### 4.1 进程级硬资源边界（外部 supervisor）

`solve --timeout-ms` 是求解器内部的协作式检查点，不能承诺“到点必停”：它只在冲突/决策计数达到节流点时才检查，且求解器返回 `Unknown` 后仍要继续执行收尾逻辑。需要“到点强制终止整棵进程树、内存超限强制失败”的服务端场景，在 CLI 外面再包一层 [scripts/run_with_limits.py](../scripts/run_with_limits.py)：

```bash
python scripts/run_with_limits.py --timeout-ms 5000 --max-rss-kb 262144 --json -- \
  _build/native/release/build/cmd/main/main.exe solve examples/formula_sat.cnf
```

- `--timeout-ms N`：墙钟上限，毫秒，`0` 关闭；从启动被包装进程开始计时。
- `--max-rss-kb N`：内存硬上限，KiB，`0` 关闭。
- `--json`：包装器在 stdout 只输出一个 JSON 对象；被包装进程的 stdout/stderr 转接到 stderr，避免破坏 JSON 流。参数解析失败时也输出单个 `status=error`、`exit_code=2` 的对象（`limits` 为 `null`，并带 `error` 字段）。
- `--` 之后才是子命令及其参数；`--` 之前只接受上述选项。
- `--self-test`：启动真实子进程验证超时、内存、退出码透传与整棵树清理。

`--json` 输出字段：

```json
{"status":"ok","exit_code":10,"wall_ms":16,"peak_rss_kb":1588,"limits":{"timeout_ms":5000,"max_rss_kb":262144},"command":["_build/native/release/build/cmd/main/main.exe","solve","examples/formula_sat.cnf"]}
```

`status` 取值：

| status | 含义 |
| --- | --- |
| `ok` | 通常表示未触碰包装器限制、进程自然结束；`exit_code` 是子进程自己的退出码（可能为 `0/1/7/10/20` 等）。首次就申请远超上限的整块内存时可能表现为子进程自己的失败码，见下文口径说明 |
| `timeout` | 墙钟限制触发，整棵树被强制终止，`exit_code=124` |
| `memory` | 内存限制触发，`exit_code=137` |
| `error` | 包装器自身参数/环境/启动错误，`exit_code=2` |

与协作式 `--timeout-ms` 的区别：

| | 求解器 `solve --timeout-ms` | 包装器 `--timeout-ms` |
| --- | --- | --- |
| 执行者 | 求解器内部单调时钟 | 外部 supervisor |
| 检查时机 | 每 256 次冲突、每 4096 次决策等节流点 | 墙钟到期立即行动 |
| 到达上限的动作 | 返回 `Unknown("墙钟截止时间 ...")`，CLI 退出 `1` | Windows `TerminateJobObject` / POSIX `killpg(SIGKILL)`，整棵树终止 |
| 结果性质 | 求解结论（未得出结论），可继续收尾、刷新 DRUP | 不是求解结论；stdout/stderr 可能停在任意中间状态 |
| 适用 | 希望求解器优雅返回、保留统计与证书中间行 | 保护延迟与内存、防止进程树失控 |

两者可以同时使用：包装器的墙钟应略大于求解器的 `--timeout-ms`，让求解器优先返回 `Unknown`；只有求解器卡死或超时后收尾过慢时，包装器才强杀。`--drup` 被强杀时 stdout 上的证书不完整，不得保存为 UNSAT 证据。

资源口径与覆盖范围：

- Windows 使用 Job Object。`--max-rss-kb` 同时映射为 `ProcessMemoryLimit`（每进程提交上限）与 `JobMemoryLimit`（作业聚合提交上限），因此约束覆盖整棵进程树按作业聚合的提交内存；峰值取 `QueryInformationJobObject` 的 `PeakJobMemoryUsed`（字节，除以 1024 得到 `peak_rss_kb`），与 `JobMemoryLimit` 同口径。`JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE` 保证包装器退出或作业句柄关闭时清理整棵树。该口径与求解器统计行 `c memory peak_rss_kb` 不同（前者是作业提交内存峰值，后者是求解器采样的进程 RSS），两者不应直接比较。
- POSIX 使用 `os.setsid` + `resource.setrlimit(RLIMIT_AS, bytes)`（`pre_exec` 中设置）+ 超时后 `os.killpg(SIGKILL)`；峰值取 `wait4` 的 `ru_maxrss`（Linux 为 KiB）。`RLIMIT_AS` 限制的是每个进程的虚拟地址空间，不是整棵树的聚合内存，也不是常驻集；需要整树聚合上限时应使用 cgroup 等外部机制。口径与 Windows 的作业提交内存不同，部署时需按平台实测校准。注意 `RLIMIT_AS` 仅在 Linux 生效，macOS/Darwin 不支持该项（见本节末条 CI 实测）。
- 限制只覆盖被包装进程及其加入作业/进程组的后代。包装器启动前已经脱离的守护进程、主动 breakaway 的进程、或独立服务不在覆盖范围内。
- Windows 无法用 `CREATE_SUSPENDED` 配合 Python `subprocess` 在“创建后、运行前”完成赋值，因此存在 `Popen` 返回到 `AssignProcessToJobObject` 之间的极短竞态窗口；实现采取“创建 job → Popen → 尽快赋值”，并依靠作业关闭时的 `KILL_ON_JOB_CLOSE` 清理已入作业的进程树。
- Windows 的 `ProcessMemoryLimit` 在超限时通常让分配失败而不是直接杀进程。包装器依据“子进程非零退出 + 作业峰值达到上限的约 95%”或已知内存类 NTSTATUS 分类为 `memory`/`137`；已完成的 SAT/UNSAT（退出码 `10/20`）不会被该启发式覆盖。这是启发式：若子进程在峰值接近上限时因其他原因非零退出，也会被归为 `memory`；若子进程第一次就申请远大于上限的整块内存、峰值未升到上限附近，则可能表现为子进程自己的失败码（`status=ok`）。这两种边界都需要结合子进程 stderr 与统计判断。
- POSIX 分支已在真实 CI 实测（GitHub Actions）。Linux（job `ubuntu-24.04 / moonc v1.0.0-rc1+3c0520448 (dev)`）：`python -I -B scripts/run_with_limits.py --self-test` 对 `timeout/memory/passthrough/tree-kill` 四个用例**全量硬门控**（缺一即失败；此前针对 `/proc VmPeak` 竞态的 `must` 白名单与 NOTE 放行已移除）。run `47734589006` 中四用例全部 `PASS`，其中 memory 用例为 `memory/137`（`wall_ms=5055`、`peak_rss_kb=56404`）；timeout+tree-kill 冒烟（`--timeout-ms 300` → `124`，孙进程被 `killpg` 清理，`grandchild dead`）与内存冒烟（`--max-rss-kb 65536` → `137`/`memory`，`peak_rss_kb=56352`）同样通过。此前“分配子进程触及上限后快速退出、`/proc/<pid>/status` 的 `VmPeak` 采样与 `wait4` 回收竞态、偶发误判 `ok/1`”的缺陷已在 `run_with_limits.py` 内根治：自检子进程在捕获 `MemoryError` 后先存活至少 5 秒再退出，POSIX 等待循环也改为先采样 `VmPeak` 再回收；真实用户场景的 `124/137/2` 语义与 JSON 字段不变。macOS（job `macos-latest / moonc v1.0.0-rc1+3c0520448 (dev)`）：timeout/124 与 tree-kill（`setsid`+`killpg`，孙进程 dead）通过；Darwin/XNU 不执行 `RLIMIT_AS`（`resource.setrlimit(RLIMIT_AS)` 在 `pre_exec` 抛 `subprocess.SubprocessError`），CI 仅在精确的 `darwin + preexec + memory` 异常签名命中时打印 `KNOWN LIMITATION` 并放行。**macOS 上 `--max-rss-kb` 内存硬限不可用、未验证**，不得依赖，改用外部内存治理；该平台限制在本次竞态修复后保持不变。

## 5. 假设与极小核心

规则检查常需要回答“在已给定的选项下，哪些选项导致冲突”。`solve_with_assumptions` 返回导致 UNSAT 的假设子集，但不保证最小；`solve_with_minimal_core` 会逐项删除并复验，得到极小核心：

```moonbit
///|
fn diagnose(clauses : Array[@src.Clause], chosen : Array[@src.Literal]) -> Unit raise {
  let (result, stats, _, core) = @src.solve_with_minimal_core(
    clauses,
    chosen,
    budget=200_000,
  )
  match result {
    @src.Unsat => println("conflict core: \{core.length()} of \{chosen.length()} assumptions")
    _ => println("no conflict; stats conflicts=\{stats.conflicts}")
  }
}
```

核心在 `Unsat` 时有效；`Unknown` 会保留未能删除的假设，因此核心仍然 UNSAT（可能不是极小）。收缩每次内部检查单独使用 `budget`，`deadline` 由所有检查共享，统计按累计工作量报告。

## 5.1 增量求解

需要在一组约束上反复问答时（例如规则引擎逐步收紧条件），用 `Solver` 保留学习子句，避免每次从头搜索：

```moonbit
///|
fn incremental_check(rules : Array[@src.Clause]) -> Unit raise {
  let solver = @src.Solver::new(max_learnts=20_000)
  for clause in rules {
    solver.add_clause(clause)
  }
  let (first, stats, _) = solver.solve(budget=100_000)
  println("first: conflicts=\{stats.conflicts} learnt=\{solver.learnt_clause_count()}")
  // 追加一条临时约束，再问一次；上次的学习子句会被复用。
  solver.add_literals([@src.literal(1, negated=true)])
  let (second, more, _) = solver.solve(budget=100_000)
  println("second: conflicts=\{more.conflicts} total=\{solver.cumulative_statistics().conflicts}")
  let _ = first
  let _ = second
}
```

契约：

- `add_clause` 只接受 `learnt=false` 的原始子句，变量编号从 1 开始；重言式与重复文字在求解时归一化。
- 学习子句跨调用持久化，`max_learnts` 是精简目标（负值取消限制）。正在作为根层赋值原因的子句会被锁定，因此存活条数可能短暂超过目标；`peak_learnt_clauses` 报告真实瞬时峰值，`learnt_clause_count` 报告本次调用结束后的存活条数。
- 需要承诺内存上限时调用 `Solver::set_hard_max_learnts(cap)` 设置硬上限（`cap=0` 关闭，默认）。达到上限后加入新学习子句前先精简，仍无法降到上限以下则本次 `solve` 返回 `Unknown("学习库硬上限 <cap> 已到达")`，不加入该子句；锁定/单元/二值子句计入上限。设置跨 `clear_learnts` / `reset` 保留，可随后调大再继续；`cap<0` 抛 `ParseError` 且不改变设置。一次性入口对应参数为 `hard_max_learnts`，CLI 为 `--hard-max-learnts N`。
- 跨调用保留根层 trail、watch 表、学习子句、VSIDS 活动度与相位；每次调用结束时撤销假设和非根层决策。追加子句会复用现有根层赋值并只传播新子句。
- 若内部搜索抛出错误，`Solver` 会丢弃学习库以避免只更新了一半的 watch 表；调用方应把该次求解视为失败。
- 一旦根层判定原公式不可满足，`solve` 直接返回 `Unsat` 且统计为零，`is_known_unsat` 为真；`reset` 清除该状态。
- 返回的 `Statistics` 是本次求解的统计，`cumulative_statistics` 是全部求解的累计值。
- 假设与核心语义和 `solve_with_assumptions` 一致；空核心表示原公式本身不可满足。
- 增量结果与一次性入口在相同输入上结论一致，回归测试覆盖随机 3-SAT 差分。

## 5.2 预处理

**默认路径（所有求解入口）**：归一化后执行 proof-safe 根层单元传播（`src/preprocess.mbt`）。

- 单元子句给出的赋值写入根层 trail，被满足子句删除、被证伪文字删除；线性 occurrence/worklist 传播，`Deadline` 每约 1024 个工作单元检查一次。
- 预处理直接导出矛盾时返回 `Unsat`，`Statistics.conflicts` 计 1；`budget=0` 时跳过预处理，保持“不启动求解工作”的语义。
- SAT 模型包含预处理赋值，`satisfies` 与 `validate_model` 对照原始输入复核。
- DRUP 证书不额外补行：化简后的子句可由检查器从原公式的根层单元传播重现。`check_drup.py` 与独立实现 `dratify` 已在无单元实例、带单元变体和发生学习库删除的变体上验证。
- 纯文字消除只保持可满足性、不是逻辑蕴含，默认关闭，证书路径不启用。

**可选有界化简**：`solve_without_proof(clauses, bounded_preprocess=true, ...)` 或 CLI `--bounded-preprocess`。

- 在默认根层化简之后追加有界 self-subsuming resolution 与变量消去（BVE），并重建 SAT 模型。
- 只适用于无假设、无证书的一次性求解；与 `--proof` / `--drup` 同时使用会被拒绝。BVE 对未来假设或增量子句不安全，因此不接入 `Solver`。
- `Statistics.preprocessed_clauses` / `preprocessed_literals` / `eliminated_variables` 报告净化简量；默认路径下前两项也可能非零，后一项为 0。

## 5.3 搜索期 proof-safe 化简

默认关闭。一次性入口用 `inprocessing=true`，增量入口用 `Solver::set_inprocessing(true)`，CLI 用 `--inprocessing`。设置只影响后续求解，跨 `clear_learnts` / `reset` 保留。

- 触发点：决策层 0 每 1000 次冲突（确定性冲突计数），以及每次增量/假设调用回到根层之后。
- 作用域：只遍历 `index >= first_learnt` 的学习子句；跳过本轮回溯刚学到的子句（`protect`）以及被根层赋值原因链引用的 locked 子句。原句区、赋值、层级、原因链都不修改。
- 允许操作：学习子句内重复文字按首次出现顺序去重；删除重言式；删除被根层真值文字满足且未被原因引用的学习子句。不新增非重言子句，也不改变非重言子句的文字集合（仅移除重复出现的文字），不做 RAT/DRAT-UP。
- 删除后同步压缩 `clauses`/`lbds`、重映射 watch 与原因下标、递减存活学习计数，`first_learnt` 语义不变；`Statistics.deleted_clauses` 计入删除条数，`peak_learnt_clauses` 仍报告真实峰值。
- 证书：删除步骤对 DRUP 合法；启用后仍只产生 RUP 新增与子句删除，`--inprocessing --drup` 的证书可直接用 `scripts/check_drup.py` 复核。默认关闭时不改变任何既有证明行。
- 资源边界：该 pass 在每次触发时线性扫描学习子句并重建 watch 映射；开销与存活学习子句数成正比，不引入额外常驻结构。默认关闭时不进入新分支，无额外时间或内存成本。
- 与假设/增量兼容：`Solver` 只在根层执行，假设与本轮非根层决策已撤销，因此不会删除依赖临时假设的赋值链；SAT 模型仍按原公式复核。

## 6. 证书验收

生成与检查：

```powershell
moon build --target native --release
.\_build\native\release\build\cmd\main\main.exe solve --drup examples\bench\php_7_6.cnf > proof.drup
python scripts\check_drup.py examples\bench\php_7_6.cnf proof.drup
```

证书流走 stdout、统计走 stderr。PowerShell 需要 7.4 或更新版本才能用 `>` 保留原始字节；旧版本请改用 Python 的 `subprocess` 重定向或 bash。

检查器从原始 CNF 出发，逐条验证新增子句的 RUP、删除子句是否存在、行尾标记与最终空子句。它面向验收样例，是独立实现而非完整 DRAT/LRAT 检查器；不覆盖大实例的性能与内存行为。证书只对 `solve_with_drup` / `solve --drup` 的 `Unsat` 结果有效，假设求解的轨迹不构成原始 CNF 的证书。

## 7. 观测指标

- `Statistics`：决策、传播、冲突、重启、累计学习、累计删除、存活学习子句峰值。`peak_learnt_clauses` 是学习库内存占用的代理指标；设置 `hard_max_learnts` 后峰值不会超过该上限（锁定/单元/二值子句也计入），超限时返回 `Unknown` 而不是继续增长。
- CLI 的 `c memory peak_rss_kb=N`：整个进程的峰值常驻内存，来自操作系统，仅原生 CLI 提供。学习库硬上限只约束存活学习子句条数，不是字节级内存配额；公式本体、watch 表与 trail 的内存另行计算。
- `solve --json`：单行结果、模型、统计与峰值内存，适合日志与流水线消费；与 `--proof`、`--drup` 互斥。

示例：

```text
{"result":"unsat","stats":{"decisions":1032,"propagations":1867,"conflicts":834,"restarts":4,"learnt_clauses":833,"deleted_clauses":444,"peak_learnt_clauses":500},"peak_rss_kb":7364}
```

## 8. 边界与部署检查清单

部署前应确认：

1. 目标平台可构建并运行；库支持 native、`wasm-gc`、`js`，CLI 仅 native。
2. 固定的 MoonBit 工具链版本与构建模式（debug/release）已记录。
3. 服务端设置了 `deadline`；对延迟敏感的场景不要把 `budget` 当作时间限制。
4. UNSAT 结论如需第三方验收，走 DRUP 证书与独立检查器流程，并保存原始 CNF。
5. SAT 结论在返回前用 `satisfies` 复核。
6. 已知限制：无并行、无常驻 inprocessing；公开实例对照只覆盖固定的 50 个 SATLIB/DIMACS 文件与 52 个 SAT Competition 工业/应用赛道实例（见 `docs/PUBLIC-BENCHMARKS.md`、`docs/PUBLIC-BENCHMARKS-INDUSTRIAL.md`）；Windows 上 `moon test --release --target native` 的测试驱动仍会因工具链 `ArrayView.join` 缺陷以 `0xC0000005` 退出，release CLI 与 release 可执行程序可正常运行。里程碑与验收判据见 [路线图](ROADMAP.md)。

## 9. 回归与基准

```powershell
moon test --target native
moon test --target wasm-gc --release
moon test --target js
python -I -B scripts\bench_solver.py --runs 10
python -I -B scripts\bench_matrix.py --runs 2
python -I -B scripts\bench_compare.py --manifest
```

`bench_matrix.py` 使用 `examples/bench/industrial/` 的 50 个本地确定性实例，校验 SHA-256、DIMACS 头与跨运行统计一致性；`bench_compare.py` 需要另装 `python-sat`，用于同机对照 MiniSat22 / Glucose3 / CaDiCaL。

基准脚本会校验退出码、统计确定性与峰值内存，输出含进程启动、解析、求解与输出时间。结果口径见 [BENCHMARKS](BENCHMARKS.md)。
