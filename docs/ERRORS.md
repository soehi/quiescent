# 错误与失败分类契约

本文固定 quiescent `0.9.1` 的错误分类：库层 `ParseError`、`Failure`、`Unknown(reason)` 与 CLI 退出码 `0/1/2/10/20` 的对应关系，各类触发点下调用方应执行的动作，以及 SAT 模型复核和 UNSAT 证书验收为什么不属于“求解错误”。逐符号签名见 [API 参考](API.md)，集成侧流程见 [集成指南](INTEGRATION.md)。

本文只描述现有行为，不新增公开 API。

## 1. 总览

| 类别 | 形态 | 典型来源 | 是求解结论吗 | 调用方处理 |
| --- | --- | --- | --- | --- |
| `ParseError(String)` | 公开 `suberror`，可捕获 | 调用方输入/参数非法：畸形 DIMACS、非正变量、`learnt=true`、负预算、负时限、负 `hard_max_learnts`、非法数独参数、非法假设 | 否 | 修正输入；不要盲目重试；CLI 退出 `2` |
| `Failure(String)` | MoonBit 运行时错误 | CLI 选项解析、文件 I/O、stdout 写入失败；库层回调抛出的错误原样传播 | 否 | 检查环境、路径、权限、调用参数；CLI 退出 `2` |
| `Unknown(reason)` | `SolveResult` 变体，不是异常 | 冲突预算耗尽、墙钟截止时间耗尽、学习库硬上限到达 | 否（未得出结论） | 提高预算/时限/硬上限重试，或按失败处理；CLI 退出 `1` |
| `Sat(model)` | `SolveResult` 变体 | 搜索或根层化简得到完整模型 | 是 | 先用 `satisfies` 复核；CLI 退出 `10` |
| `Unsat` | `SolveResult` 变体 | 搜索完成或根层矛盾 | 是 | 需要第三方证据时生成 DRUP；CLI 退出 `20` |

判定标准：只有 `Sat` 与 `Unsat` 是结论；`Unknown` 是“没有答案”；`ParseError` 与 `Failure` 是“没有执行完或没有执行”。

## 2. 库层三类错误/非结论

### 2.1 `ParseError`

`ParseError(String)` 定义在 `src/types.mbt`，是调用方输入问题。典型触发点：

- `parse_dimacs`：缺 `p cnf` 头、`cnf` 关键字错误、非法文字、整数溢出、缺少子句结束符 `0`、非法 UTF-8/BOM 等；
- `solve` / `solve_with_assumptions` / `solve_without_proof` / `solve_with_drup` / `Solver::solve`：`budget < 0`、子句 `learnt=true`、变量编号非正、假设变量非正；`solve` / `solve_without_proof` / `solve_with_drup` 的 `hard_max_learnts < 0`，以及 `Solver::set_hard_max_learnts(cap)` 的 `cap < 0`；
- `make_deadline`：`milliseconds < 0`；
- `preprocess`、`Solver::add_clause` / `add_literals`、`encode_sudoku`：输入契约不满足。

DIMACS 解析错误的消息带位置：

```text
line 3, column 1 (byte offset 12): expected a token
```

库层内部还会抛出 `ParseError("MODEL_MISSING")`、`ParseError("MODEL_UNSAT")` 以及冲突分析失败类消息；这些不是输入错误，见第 5 节。

### 2.2 `Failure`

`Failure` 是 MoonBit 运行时错误，不是公开的 `suberror`。在 CLI 中它来自：

- 选项/命令解析：`invalid --budget value ...`、`unknown solve option ...`、`unknown command ...`；
- 文件 I/O：`cannot open input '...'`、`cannot read input`；
- 输出失败：`cannot write to stdout`、`cannot flush ...`。

CLI 的通用 `catch` 分支把错误格式化为 `quiescent: error: Failure: <消息>` 并以退出码 `2` 结束。库层如果收到回调（如 `solve_with_drup` 的 `emit`）抛出的错误，会原样向上传播，不会改写成 `ParseError`。

### 2.3 `Unknown(reason)`

`Unknown` 不是异常，是 `SolveResult` 的第三个变体。当前实现产生三类原因：

| 原因字符串 | 触发条件 |
| --- | --- |
| `冲突预算 <budget> 已耗尽` | 冲突数超过 `budget` |
| `墙钟截止时间 <milliseconds> ms 已用完` | `Deadline` 到期 |
| `学习库硬上限 <cap> 已到达` | `hard_max_learnts > 0`，加入新学习子句前存活条数已达上限，精简后仍无法降到上限以下 |

- `budget = 0` 跳过预处理，并禁止冲突搜索；根层即可判定的公式仍可直接返回 `Sat` / `Unsat`，否则首次非根层冲突后返回 `Unknown`。
- 硬上限只在使用方显式设置 `hard_max_learnts > 0`（或 `Solver::set_hard_max_learnts`）时生效；默认 `0` 不产生该原因。触发时该冲突的新学习子句不加入，DRUP 输出停留在中间行，不输出最终空子句。
- 墙钟截止时间使用单调时钟，结果依赖机器速度；同一预算与输入下 `Unknown` 字符串是稳定的，但跨机器不保证。
- `Unknown` 不是错误：不要映射为 `ParseError`，也不要当作 `Unsat`。

## 3. CLI 退出码映射

库层类别到 CLI 退出码的直接映射：

| 库层类别 | CLI 退出码 |
| --- | --- |
| 帮助/版本/`encode` 成功 | `0` |
| `Unknown(reason)` | `1` |
| `ParseError` / `Failure` | `2` |
| `Sat(model)` | `10` |
| `Unsat` | `20` |

按退出码展开：

| 退出码 | 触发条件 | 状态输出去向 | stderr 形态 |
| --- | --- | --- | --- |
| `0` | 帮助、版本、`encode` 成功 | 帮助/版本/DIMACS 文本到 stdout | 通常为空 |
| `1` | 求解结果为 `Unknown`（预算、`--timeout-ms` 或 `--hard-max-learnts` 耗尽） | 非 `--drup` 时 `UNKNOWN: <reason>` 到 stdout；`--drup` 时到 stderr | 空或 `UNKNOWN: ...` |
| `2` | `ParseError`、`Failure`、用法错误、I/O 错误 | stdout 通常为空 | `quiescent: error: <ParseError 消息>` 或 `quiescent: error: Failure: <消息>` |
| `10` | 求解结果为 `Sat` | `SAT`、`v ...`、统计（受 `--quiet` / `--json` 影响） | 通常为空 |
| `20` | 求解结果为 `Unsat` | `UNSAT`、统计；`--drup` 时 stdout 是证书流 | 通常为空 |

补充约束：

- `solve` 的 `--proof`、`--json`、`--drup` 不改变 `10/20/1` 的退出码；`--quiet` 只抑制状态行，不改变退出码。
- `sudoku` 与 `queens` 命令同样用 `10/20/1` 表示结果；`encode` 成功为 `0`。
- 只有退出码 `20` 且外部检查器通过时，`--drup` 输出才是完整 UNSAT 证书。
- 帮助/版本/编码失败（例如缺少参数）仍走 `ParseError` / `Failure`，退出 `2`。

### 3.1 包装器退出码（进程级硬边界）

[scripts/run_with_limits.py](../scripts/run_with_limits.py) 是 CLI 外部的 supervisor，用 Job Object（Windows）或 `setsid` + `RLIMIT_AS` + `killpg`（POSIX）强制约束整棵进程树。它的退出码与求解器契约分开解释：

| 退出码 | 来源 | `--json` status | 含义 | 调用方处理 |
| --- | --- | --- | --- | --- |
| `124` | 包装器 | `timeout` | 墙钟上限触发，整棵树被 `TerminateJobObject` / `SIGKILL` 强杀 | 不是 `Unknown`，不是 `Unsat`；调大 `--timeout-ms`、拆分任务或降低输入规模后重跑 |
| `137` | 包装器 | `memory` | 内存硬上限触发（Windows `PeakJobMemoryUsed`+退出码分类；POSIX `ru_maxrss`/`VmPeak` 分类） | 不是求解结论；调大 `--max-rss-kb` 或降低输入规模后重跑 |
| `2` | 包装器 | `error` | 包装器参数非法、子命令缺失、环境/启动失败 | 修正包装器调用或运行环境；不要当作求解失败重试 |
| `0/1/2/10/20` | 子进程 | `ok` | 限制未触发，退出码原样透传，按第 3 节解释 | 按求解器契约处理；例如 `1` 且输出 `UNKNOWN` 才是协作式超时 |

要点：

- 包装器的 `124/137` 表示“外部限制打断了执行”，**不是** `Unknown` 求解结论，也**不是** `Unsat`。不要把 `124` 映射为 `1`，不要把 `137` 映射为 `20`。
- 只有求解器自己的 `--timeout-ms` 到期才产生 `Unknown("墙钟截止时间 ... 已用完")` 并退出 `1`；包装器的 `--timeout-ms` 到点直接杀树，退出 `124`。
- 包装器 `2` 与子进程 `2` 都可能出现：前者 `status=error` 且 `peak_rss_kb=null`（参数解析失败时 `--json` 同样输出单个 error 对象），后者 `status=ok` 且子进程已按 CLI 契约打印 `quiescent: error: ...`。
- `--json` 下 stdout 只有一个包装器 JSON 对象，子进程输出在 stderr。判定限制是否触发看 `status`，不要只看退出码数值：子进程自己也可能以 `137`（被外部信号杀）或 `124` 退出。
- Windows 同时设置 `ProcessMemoryLimit`（每进程）与 `JobMemoryLimit`（作业聚合），`--max-rss-kb` 约束整棵进程树的聚合提交内存。超限通常表现为分配失败而非进程被杀；包装器在“子进程非零退出 + 作业峰值达到上限约 95%”或命中内存类 NTSTATUS 时判为 `memory`；已完成的 SAT/UNSAT（退出码 `10/20`）不会被该启发式覆盖。若第一次就申请远超上限的整块内存且峰值未接近上限，可能透传子进程自己的失败码（`status=ok`）；反之，峰值接近上限时的其他非零退出也可能被归为 `memory`。POSIX 的 `RLIMIT_AS` 是每进程上限，不约束整树聚合内存。这两类边界应结合子进程 stderr 判断，不应改写成求解结论。
- POSIX 分支已在真实 CI 实测（GitHub Actions，CI run `47734589006`、`47735342954`，三平台 job 均 success）。Linux（job `ubuntu-24.04 / moonc v1.0.0-rc1+3c0520448 (dev)`）：`python -I -B scripts/run_with_limits.py --self-test` 四用例全量硬门控并通过（见下一条），`--timeout-ms 300` 包装休眠子进程返回 `124`、`--max-rss-kb 65536` 包装超限分配返回 `137`/`memory`（`peak_rss_kb=56352`）。macOS（job `macos-latest / moonc v1.0.0-rc1+3c0520448 (dev)`）：timeout/124 与 tree-kill（`setsid`+`killpg`）通过；但 Darwin 不支持 `RLIMIT_AS`（`setrlimit` 在 `pre_exec` 抛 `subprocess.SubprocessError`），`--max-rss-kb` 内存硬限在 macOS 不可用，CI 仅在精确的 `darwin + preexec + memory` 签名下判定为已知平台限制（打印 `KNOWN LIMITATION`）。`RLIMIT_AS` 限制虚拟地址空间，与 Windows 的提交内存口径不同；macOS 上禁用 `--max-rss-kb`，改用外部内存治理；**macOS 内存硬限在本次修复后仍未验证**。
- Linux 自检稳定性（竞态已根治）：内置 `--self-test` 的 `memory` 用例依据 `wait4.ru_maxrss` 与 `/proc/<pid>/status` 的 `VmPeak` 归类；此前分配子进程在触及上限后立即退出，`VmPeak` 采样与 `wait4` 回收竞态，会偶发误判为 `ok/1`（历史观测：run `47662413894`、`47664601217`）。现已在 `run_with_limits.py` 内修复：自检子进程捕获 `MemoryError` 后先存活至少 5 秒再退出，POSIX 等待循环也改为先采样 `VmPeak` 再回收。CI 已恢复 Linux 全量硬门控——`timeout/memory/passthrough/tree-kill` 缺一即失败，`must` 白名单与 NOTE 放行已移除。真实 CI run `47734589006`、`47735342954` 中四用例全部 `PASS`，memory 用例稳定输出 `memory/137`（`wall_ms≈5055`、`peak_rss_kb≈56404`）；真实用户场景的 `124/137/2` 语义、JSON 字段与 Windows 分类逻辑未变。

## 4. 触发点与调用方动作

| 场景 | 库层表现 | CLI 表现（实测） | 调用方动作 |
| --- | --- | --- | --- |
| 负预算 | 求解入口抛 `ParseError("budget 必须为非负数")` | `solve --budget -1` 在选项解析阶段以 `Failure: invalid --budget value '-1': expected a non-negative integer` 退出 `2` | 调用前校验 `budget >= 0`；CLI 用户修正参数 |
| 预算耗尽 | 返回 `Unknown("冲突预算 N 已耗尽")` | 退出 `1`，非 `--drup` 时 stdout 打印 `UNKNOWN: ...` | 提高预算重试；或把“未知”传给上游，不要当作 UNSAT |
| 负 deadline | `make_deadline(-1)` 抛 `ParseError("墙钟截止时间必须为非负数")` | `solve --timeout-ms -1` 在选项解析阶段以 `Failure: invalid --timeout-ms value '-1': expected a non-negative integer` 退出 `2` | 调用前校验毫秒数非负；CLI 用户修正参数 |
| deadline 到期 | 返回 `Unknown("墙钟截止时间 N ms 已用完")` | 退出 `1`；`--drup` 时 `UNKNOWN: ...` 到 stderr | 增大时限重试；对延迟敏感场景同时保留冲突预算 |
| 负硬上限 | `solve` / `solve_without_proof` / `solve_with_drup` 抛 `ParseError("hard_max_learnts 必须为非负数：-1")`；`Solver::set_hard_max_learnts(-1)` 同样抛出且不改变设置 | `solve --hard-max-learnts -1` 在选项解析阶段以 `Failure: invalid --hard-max-learnts value '-1': expected a non-negative integer` 退出 `2` | 调用前校验 `hard_max_learnts >= 0`；CLI 用户修正参数 |
| 学习库硬上限到达 | 返回 `Unknown("学习库硬上限 N 已到达")`，不加入触发冲突的新学习子句 | 退出 `1`；非 `--drup` 时 stdout 打印 `UNKNOWN: ...`；`--drup` 输出无最终空子句 | 调大 `hard_max_learnts`、`clear_learnts` / `reset` 后重试，或把“未知”传给上游 |
| DIMACS 畸形 | `parse_dimacs` 抛 `ParseError`，消息含行、列、字节偏移 | stderr 为 `quiescent: error: line L, column C (byte offset B): ...`，退出 `2` | 修正 CNF 输入；不要用同一输入重试；检查头、文字与每行结尾 `0` |
| 文件 I/O | 库层由调用方自行读文件，阅读错误由调用方负责 | `cannot open input ...` / `cannot read input`，`Failure` 前缀，退出 `2` | 检查路径、权限、编码；CLI 用户修正文件名 |
| 选项/命令错误 | 不进入库层 | `Failure: unknown solve option ...`、`Failure: unknown command ...`，退出 `2` | 修正调用命令；不要在服务端把这类错误重试为求解失败 |
| `learnt=true` 子句 | `solve` / `preprocess` / `Solver::add_clause` 抛 `ParseError` | DIMACS 没有 `learnt` 位，`parse_dimacs` 始终产出 `learnt=false`；CLI 无法表达该输入，见 4.1 | 库调用方改用 `make_clause`；不要把 `learnt` 子句传入公共求解入口 |
| 空公式 `p cnf 0 0` | `parse_dimacs` 返回空数组；`solve` 返回 `Sat([])` | 退出 `10`，stdout 为 `SAT` / `v 0` / 统计；stderr 为空 | 记录为 SAT 出口，不要记为错误或 `2` |

### 4.1 `learnt=true` 的 CLI 表达方式（真实行为）

DIMACS CNF 格式没有“学习子句”标记。`src/dimacs.mbt` 的 `read_clause` 固定构造 `{ literals, learnt: false }`，所以 CLI 的 `solve` 输入永远不可能产生 `learnt=true`。黑盒脚本因此把该用例记录为：

- 输入 `p cnf 1 1\n1 0\n`；
- 实际退出码 `10`，stderr 为空，stdout 为 `SAT` / `v 1 0`；
- 这不是“CLI 接受了学习子句”，而是“CLI 无法表达学习子句”。

库层拒绝 `learnt=true` 的行为由 `src/error_test.mbt` 覆盖；不要为了构造 CLI 用例去修改 CLI 或 DIMACS 解析器。

### 4.2 实测 stderr 样例

```text
$ main.exe solve --budget -1 < empty.cnf
quiescent: error: Failure: invalid --budget value '-1': expected a non-negative integer
# exit 2

$ main.exe solve missing.cnf
quiescent: error: Failure: cannot open input 'missing.cnf'
# exit 2

$ printf 'p cnf 1 1\n1\n' | main.exe solve
quiescent: error: line 3, column 1 (byte offset 12): expected a token
# exit 2

$ main.exe frobnicate
quiescent: error: Failure: unknown command 'frobnicate' (try --help)
# exit 2

$ printf 'p cnf 0 0\n' | main.exe solve
SAT
v 0
# exit 10，不是错误
```

## 5. 不属于求解错误的两种失败

### 5.1 SAT 模型复核失败

求解器在返回 `Sat(model)` 前内部调用模型复核（`validate_model`）。复核失败会抛出 `ParseError("MODEL_MISSING")` 或 `ParseError("MODEL_UNSAT")`，但这表示求解器内部一致性缺陷，不是调用方输入错误，也不是 `Unsat` 或 `Unknown`：

- 不要把它归类为“输入非法”，不要据此修正 CNF；
- 应视为求解器缺陷，记录输入与工具链版本并上报；
- 调用方侧 `satisfies(clauses, model)` 返回 `false` 同样表示模型不可信，应作为内部错误处理；它不是求解结论，也不对应 CLI 的 `2` 退出码（CLI 不执行外部模型复核）。

### 5.2 UNSAT 证书失败

`solve_with_drup` / `solve --drup` 只在结果为 `Unsat` 时生成完整证书。外部检查器（`drat-trim`、`scripts/check_drup.py`）拒绝证书时：

- `SolveResult` 仍然是 `Unsat`，CLI 退出码仍然是 `20`；
- 失败发生在证书验收阶段，不是求解错误，不应改写为 `ParseError` / `Failure` / 退出码 `2`；
- 应保留原始 CNF 与 DRUP 文件，把检查器输出作为证据流水线失败处理；
- `Sat` / `Unknown` 产生的中间 DRUP 行不是证书；`Unknown` 仍然是退出码 `1`。

## 6. 可执行验证

黑盒脚本位于 `scripts/check_cli_errors.py`，默认运行 release CLI：

```bash
moon build --target native --release
python -I -B scripts/check_cli_errors.py
python -I -B scripts/check_cli_errors.py --json --timeout 30
python -I -B scripts/check_cli_errors.py \
  --cli _build/native/release/build/cmd/main/main.exe
```

脚本覆盖的用例与判定：

| 用例 | 输入 | 期望退出码 | stderr 类别 |
| --- | --- | --- | --- |
| `negative-budget` | `solve --budget -1` | `2` | `usage`（`Failure:`） |
| `negative-timeout` | `solve --timeout-ms -1` | `2` | `usage`（`Failure:`） |
| `illegal-option` | `solve --no-such-option` | `2` | `usage`（`Failure:`） |
| `missing-file` | `solve <不存在的路径>` | `2` | `io`（`Failure: cannot open input`） |
| `malformed-stdin` | stdin 为缺 `0` 的 DIMACS | `2` | `parse`（带行/列/偏移，无 `Failure:` 前缀） |
| `learnt-true-input` | stdin 为普通子句（见 4.1） | `10` | `none` |
| `unknown-command` | `frobnicate` | `2` | `unknown-command`（`Failure:`） |
| `empty-formula` | stdin 为 `p cnf 0 0` | `10` | `none` |

脚本退出码：`0` 全部通过，`1` 至少一个用例不符合预期，`2` CLI 缺失或调用参数非法。`--json` 输出每个用例的实际退出码、实际 stderr 首行、类别、期望值与失败原因。

库层测试位于 `src/error_test.mbt`，覆盖负预算、`learnt=true`、空公式 SAT、畸形 DIMACS、负 `make_deadline` 与预算耗尽 `Unknown`；与黑盒脚本一起运行：

```bash
moon test --target native
python -I -B scripts/check_cli_errors.py
```
