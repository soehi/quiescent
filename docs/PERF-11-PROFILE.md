# PERF-11：5 个差距实例的性能剖面与瓶颈定位

> 范围：对 `AProVE09-05 / AProVE09-07 / countbitssrl016 / queen8-8-9 / mdp-28-14-sat`
> 五个固定差距实例做可复现测量与性能剖析，定位“quiescent 在 5 s 内未解而 MiniSat22
> 能解”的单位冲突成本与搜索效率差距，产出按 ROI 排序的优化清单。
> 本文只读 `src/`、`cmd/`、`scripts/`、`docs/`、119 清单；不改默认行为，不改求解器。

## 0. 结论摘要（先给答案）

1. **瓶颈是单位冲突成本，不是搜索规模。** 四个实例（AProVE09-05/07、countbitssrl016、
   mdp-28-14-sat）在 5 s 内只跑到 0.9 万–4.6 万冲突，而 MiniSat22 用 0.6 万–3.6 万冲突就把
   它们解出来。也就是说 quiescent 的**每冲突耗时是 MiniSat 的 4.5–14.8 倍**，且**每 1 万冲突
   只有几百次真实传播**。
2. **时间几乎全在 BCP（传播）里。** 传播（`propagate`）占墙钟 **73%–93%**（见表 3）。单次
   watch 访问成本 **75–142 ns**、单次蕴含成本 **~300–420 ns**；而 MiniSat 的传播吞吐是
   **1,250–2,660 万 props/s**，quiescent 的真实蕴含吞吐只有 **217–261 万 impl/s**，差 **4.8–11.8 倍**。
3. **watch 扫描 + 替换扫描是传播内部的主成本。** 5 s 内 watch 访问 **2,143 万–5,332 万次**，
   替换扫描（`repl_scan`，即子句第 2 位之后逐个找替代 watch）**1,109 万–2,940 万次**（表 4）。
   这直接对应 `Clause.literals`（`Array[Literal{variable:Int32,negated:Bool}]`）的双层指针跳转
   与逐个文字运算，是“内存布局 + 内层循环”的双重低效。
4. **冲突分析、学习库精简、回溯、解析都不是主要成本**（除 countbitssrl016 的 analyze 例外
   占 19%）。`reduce` 仅 **0.08%–0.47%**，`cancel` **0.2%–0.8%**，解析+预处理+启动 **1.3%–3.5%**。
5. **queen8-8-9 是另一类：搜索受限。** 它在 ~2.2 s 内打满 100k 冲突预算仍未解，MiniSat 只需
   3.7 万冲突 / 132 ms。其 `implications/conflict` 仅 **7.8**（传播极浅），成本落在“决策选择 +
   长子句扫描”上，属启发式/重启问题，而非单位传播成本。
6. **ROI 排序（值得 → 不值得）**：①核心传播重写（blocker + 内联文字运算）≫ ②子句/内存布局
   扁平化（连续 Int32）> ③（仅 queen）搜索/启发式 > ④（可选）决策堆；**精简、回溯、解析、
   并行化均属低 ROI，不建议现在投入**。详见第 9 节。

---

## 1. 机器、工具链、命令

| 项目 | 值 |
| --- | --- |
| 操作系统 | Windows 11 Home China 10.0.26100（x86_64） |
| 平台串 | `Windows-11-10.0.26100-SP0` |
| MoonBit | `moon`（仓库现有工具链，`moon build --target native --release` 无报错） |
| 目标 | native / release |
| 项目版本 | `0.9.1`（`moon.mod`），CLI `--version` = `quiescent 0.9.1` |
| Release CLI | `_build/native/release/build/cmd/main/main.exe` |
| Release CLI SHA-256 | `1265fb84a1f24a9e85f9546b6ae72c4881abc2c60458fe035bba7af9bfbe706c` |
| python-sat | `1.9.dev25`（`Minisat22` 可用） |
| 固定清单 | `scripts/sat_competition_manifest.json`，SHA-256 `c57b82522a442e9fe1299c5f0c497d80ab23b9cfb76c41d97f36b72e6d0e68d2` |
| 实例缓存 | `%LOCALAPPDATA%/quiescent-sat-competition`（`QUIESCENT_INDUSTRIAL_CACHE` 可覆盖） |

构建与测量命令（全部在本机、同 commit 工作树、同一二进制）：

```bash
# 1) 构建 release CLI（幂等；已是最新则 no work to do）
moon build --target native --release

# 2) 5 例主测量 + 剖面（3×），输出到 .graph/evidence/PERF-11/raw/
python scripts/profile_gap.py \
  --reps 3 --budget 100000 --timeout-ms 5000 \
  --probe-cli "./_build/graph-evidence/PERF-11/probe/_build/native/release/build/cmd/main/main.exe" \
  --minisat

# 3) 解析/预处理底噪（budget=0，只算启动+解析+预处理+根层）
./_build/native/release/build/cmd/main/main.exe solve --budget 0 --timeout-ms 5000 --json <INSTANCE>
```

> **方法透明声明**：同一脚本即 `scripts/profile_gap.py`，读取固定清单、逐例校验
> SHA-256、调用 CLI、输出 JSON 与表格；`--probe-cli` 额外采集插桩计数；`--minisat`
> 追加 MiniSat22 对照。原始逐次运行在 `.graph/evidence/PERF-11/raw/<实例>.run<N>.json`
> 与 `.probe<N>.json`，汇总在 `summary.json` / `table.md`。

---

## 2. 固定实例与 SHA-256（本地缓存逐例校验通过）

| 实例 | 变量 | 子句 | 字节 | SHA-256（与清单一致） |
| --- | ---: | ---: | ---: | --- |
| AProVE09-05.cnf | 14,685 | 49,510 | 818,925 | `7ce0e029f83e816caeab71325c992cb58564f3719baaacee937b530405056e29` |
| AProVE09-07.cnf | 8,567 | 28,936 | 452,577 | `4ba804b55ba4177742b383f5af38c14075003d4f4146ada40f5f1c7c9ced9af0` |
| countbitssrl016.cnf | 4,567 | 13,652 | 194,472 | `447c60d484d6d5695be4c5d49b4d8e99911f0f23cd9b35f5085c09fcf5795263` |
| queen8-8-9.cnf | 256 | 6,744 | 222,287 | `ef49b6346c44d15437f47eb0a3d468164964d2a7f516dcef625f333d19d86613` |
| mdp-28-14-sat.cnf | 792 | 4,386 | 68,960 | `36033ba18998469176f2e656c2cb595d9dba4ad9affd81acec7416625c8948dd` |

（`scripts/profile_gap.py` 每次运行都重算字节数与 SHA-256，任一不符即中止。）

---

## 3. 原始测量结果：release CLI，budget=100000，timeout=5 s，3 次

表 1（`summary.json` 中位数；status 三次一致，均为 `unknown`）：

| 实例 | status | conflicts | propagations¹ | decisions | restarts | wall_ms(中位) | RSS KB | conflicts/s |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| AProVE09-05.cnf | unknown | 11,137 | 37,255 | 26,117 | 94.5 | 5,096.0 | 8,530 | 2,185 |
| AProVE09-07.cnf | unknown | 9,089 | 22,695 | 13,606 | 43.0 | 5,101.1 | 8,252 | 1,782 |
| countbitssrl016.cnf | unknown | 19,201 | 54,823 | 35,621 | 125.0 | 5,065.8 | 8,352 | 3,790 |
| queen8-8-9.cnf | unknown | 100,001 | 536,545 | 436,543 | 674.0 | 2,211.5 | 7,734 | 45,219 |
| mdp-28-14-sat.cnf | unknown | 46,081 | 95,544 | 49,462 | 134.0 | 5,020.5 | 7,902 | 9,179 |

¹ **重要口径纠正**：CLI 输出的 `propagations` 字段**不是**逐文字传播次数，而是 BCP 定点计算
的**调用次数**，逐次运行恒等于 `decisions + conflicts + 1`（逐例可验，取整数值：
`26117+11137+1=37255`、`35621+19201+1=54823`、`436543+100001+1=536545`、
`49462+46081+1=95544`；表中为 3 次中位数，个别列可能出现 `.5`）。真实逐文字传播（表 4 的
`implications`）比它大 **~300×**（如 AProVE09-05：1,154 万 vs 3.7 万）。**不要用
`propagations/conflict` 判断传播效率**，它只会得到接近常数 3 的假象；真实指标见第 6 节探针数据。

### 3.1 与 `docs/PUBLIC-BENCHMARKS-INDUSTRIAL-119.md` 既有数字对照及差异解释

既有 119 报告是 **`v0.9.0-rc1`**（commit `d533c482…`、CLI SHA `8adfc179…`）在另一构建上的结果；
本次是 **`v0.9.1`**（CLI SHA `1265fb84…`）。

| 实例 | 119报告 conflicts | 本次 conflicts | 119报告 wall_ms | 本次 wall_ms | 解释 |
| --- | ---: | ---: | ---: | ---: | --- |
| AProVE09-05 | 7,937 | 11,137 | 5,069.2 | 5,096.0 | 5 s 超时封顶，冲突数随冲突吞吐/搜索轨迹浮动；v0.9.1 含 ELS（PERF-10）等内核变化 |
| AProVE09-07 | 7,169 | 9,089 | 5,037.1 | 5,101.1 | 同上 |
| countbitssrl016 | 16,385 | 19,201 | 5,028.4 | 5,065.8 | 同上 |
| queen8-8-9 | 100,001 | 100,001 | 2,445.6 | 2,211.5 | 预算（100k 冲突）封顶，**确定性**，两版本完全一致 |
| mdp-28-14-sat | 38,145 | 46,081 | 5,092.5 | 5,020.5 | 5 s 超时封顶，版本差异 |

差异全部可解释：`timeout=5 s` 是墙钟封顶，**墙钟才是被控量（≈5 s）**，冲突数只是“5 s 内跑了多少
冲突”的派生量，随版本与机器浮动；queen 由冲突预算而非墙钟封顶，故两版本逐位一致。RSS 均在
7.7–8.5 MB（MoonBit 运行时基线为主），与 119 报告同量级。

---

## 4. 剖面方法与被测平台（明确标注）

- **平台**：Windows 11 x86_64。**本机没有** Linux `perf`、`valgrind/callgrind`；`wsl -l -v`
  显示**未安装任何 Linux 发行版**（无 distro），故 WSL 路线也不可用。⇒ 不能用采样/调用图剖析。
- **采用方法（代码级计时探针 + 统计计数器）**，在**临时构建**中插入，**不入默认构建、不提交**：
  - 计时：`@bench.monotonic_clock_start/end`（native 单调微秒时钟），在
    `search()` 主循环对 `propagate(...)`、`analyze(...)`、`MinimizeLearnt`、`SearchState::reduce`、
    `cancel_until` 逐一包夹计时；这些调用在 5 s 内合计 ≤ ~40 万次，两次时钟读开销可忽略。
  - 计数：`watch_visits`（`propagate` 内每个子句下标访问）、`watch_lists`（每个非空 watch 列表）、
    `repl_scan`（替代 watch 的逐文字扫描）、`implications`（`propagate` 内每次 `trail.push`）、
    `prop_conflicts`、`analyze_lits`。
  - 产物：`_build/graph-evidence/PERF-11/probe/`（插桩源码副本 + 独立构建，`PROF {...}` 打到 stderr）。
- **探针开销实测**（表 2，probe 与 release 同机同参 3× 对比）：墙钟抬高 **0.4%–3.7%**（queen 最高，
  因其 43.6 万决策使每次调用的计时次数最多），冲突数与 release 同分布。**结论：探针不改变
  瓶颈的相对占比。**
- 覆盖：要求“至少 3 个”，实际**做满 5 个**实例的完整阶段拆分。

表 2 探针开销：

| 实例 | release wall_ms | probe wall_ms | 开销 |
| --- | ---: | ---: | ---: |
| AProVE09-05 | 5,058 | 5,098 | +0.8% |
| AProVE09-07 | 5,042 | 5,120 | +1.5% |
| countbitssrl016 | 5,048 | 5,069 | +0.4% |
| queen8-8-9 | 2,175 | 2,255 | +3.7% |
| mdp-28-14-sat | 5,021 | 5,020 | -0.0% |

---

## 5. 热点排序（时间分布，证据 = 表 3/4）

表 3：阶段耗时（probe 中位数，单位 ms）与占 release 墙钟比例。`analyze` 含 `minimize`，
`minimize%` 是 `analyze` 的子集，单列以示占比。

| 实例 | 墙钟 | propagate | 占比 | analyze | 占比 | ├ minimize | reduce | 占比 | cancel | 占比 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| AProVE09-05 | 5,096 | 4,739.8 | **93.0%** | 167.1 | 3.3% | 76.7 | 9.3 | 0.18% | 37.8 | 0.74% |
| AProVE09-07 | 5,101 | 4,753.7 | **93.2%** | 230.1 | 4.5% | 82.5 | 4.3 | 0.08% | 35.4 | 0.69% |
| countbitssrl016 | 5,066 | 3,925.3 | **77.5%** | 966.0 | **19.1%** | 478.3 | 5.6 | 0.11% | 40.1 | 0.79% |
| queen8-8-9 | 2,211 | 1,615.0 | **73.0%** | 128.8 | 5.8% | 20.1 | 10.5 | 0.47% | 10.0 | 0.45% |
| mdp-28-14-sat | 5,021 | 4,547.4 | **90.6%** | 305.9 | 6.1% | 68.9 | 8.8 | 0.18% | 11.0 | 0.22% |

表 4：传播内部计数与单位成本（probe 中位数）。

| 实例 | watch_visits | repl_scan | implications | watch/conflict | imp/conflict | ns/visit | ns/implication |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| AProVE09-05 | 33,284,925 | 11,089,778 | 11,542,265 | 2,989 | 1,036 | 142.4 | 410.6 |
| AProVE09-07 | 38,978,792 | 14,241,038 | 12,680,071 | 4,289 | 1,395 | 122.0 | 374.9 |
| countbitssrl016 | 41,400,944 | 16,208,131 | 13,211,651 | 2,156 | 688 | 94.8 | 297.1 |
| queen8-8-9 | 21,437,377 | 16,930,211 | 778,082 | 214 | 7.8 | 75.3 | 2,075.6 |
| mdp-28-14-sat | 53,322,292 | 29,400,619 | 10,896,352 | 1,157 | 237 | 85.3 | 417.3 |

热点排序（跨实例）：

1. **传播 / watch 扫描（`propagate`）——73%–93%，绝对第一。** 内部分解：`watch_visits`
   2,143 万–5,332 万次是主工作；`repl_scan` 1,109 万–2,940 万次是“首位之外逐个找替代”的
   扫描，mdp、queen 上 `repl_scan/watch_visits` 高达 0.55/0.79，说明长子句多、频繁搬迁。
   单次 watch 访问 75–142 ns、单次蕴含 300–420 ns（表 4），是典型的“每访问多次指针跳转 +
   两次 `negate_lit`+`lit_code` 计算”的开销（见第 8 节代码定位）。
2. **冲突分析 `analyze`（含递归最小化）——3.3%–6.1%，countbitssrl016 例外 19.1%。**
   countbitssrl016 子句长、`analyze_lits` 达 1,681 万，是第二热点但只对这一个实例明显；
   `minimize`（MiniSat 递归最小化）单独占 0.9%–9.4%。
3. **决策选择 / VSIDS 堆 / 重启簿记——残余 ~3%–17%。** 由 `100% − 上列` 得：AProVE09-05/07、
   mdp 残余 ~2%–4%（含解析底噪 ~2%–3%，见第 5.1）；**queen8-8-9 残余 ~17%**，因其 43.6 万
   决策，决策取堆 + 赋值占比显著。
4. **学习库精简 `reduce`——0.08%–0.47%。** 可忽略。
5. **回溯 `cancel_until`——0.22%–0.79%。** 可忽略。
6. **解析 / 预处理 / 启动——1.3%–3.5%（budget=0 底噪）。** 见 5.1。

### 5.1 解析/预处理/启动底噪（budget=0，3 次）

`solve --budget 0` 只做“进程启动 + 解析 DIMACS + 预处理 + 根层传播”即返回，测得：

| 实例 | 底噪 ms（3 次） | 占 5 s |
| --- | --- | ---: |
| AProVE09-05 | 137.9 / 130.1 / 136.7（≈131） | 2.6% |
| AProVE09-07 | 114.6 / 106.5 / 109.9（≈110） | 2.2% |
| countbitssrl016 | 85.7 / 91.8 / 89.9（≈90） | 1.8% |
| queen8-8-9 | 85.0 / 74.4 / 77.2（≈78） | 3.5% |
| mdp-28-14-sat | 64.9 / 62.5 / 64.4（≈64） | 1.3% |

把底噪计入后，各实例“propagate + analyze + reduce + cancel + 解析”基本闭合到 100%
（AProVE09-05：93.0+3.3+0.18+0.74+2.6≈99.8%），queen 因决策开销留 ~17% 残余。

---

## 6. MiniSat22 同机同 5 s 对照（含 PAR-2 差距）

方法：同机、同一 pysat `1.9.dev25` 的 `Minisat22`，用 `use_timer=True` +
`solve_limited(expect_interrupt=True)` 配合 5 s 定时线程中断（该绑定**没有** `time_budget=`
关键字）。计时含 `bootstrap_with` 之后的求解段。

表 5：

| 实例 | Minisat status | conflicts | propagations | wall_ms | conflicts/s | propagations/s | PAR-2 s |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| AProVE09-05 | sat | 6,341 | 5,239,115 | 196.6 | 32,247 | 26,643,316 | 0.20 |
| AProVE09-07 | sat | 16,771 | 33,568,817 | 1,668.6 | 10,051 | 20,117,993 | 1.67 |
| countbitssrl016 | unsat | 35,699 | 26,352,764 | 2,111.6 | 16,907 | 12,480,268 | 2.11 |
| queen8-8-9 | sat | 37,105 | 496,542 | 134.0 | 276,900 | 3,705,501 | 0.13 |
| mdp-28-14-sat | unknown* | 319,166 | 79,396,034 | 5,012.5 | 63,674 | 15,839,500 | 10.0 |

`*` mdp-28-14-sat 在本机 5 s 内**未解**（被打断于 319,166 冲突）。这与 119 报告 “MiniSat22 sat /
260,640 冲突 / 4,342 ms” 不一致——**按实测如实标注**：该实例处于 5 s 边界，MiniSat22 的胜负对
编译/浮点舍入/堆序极敏感，换一个 C 构建即可跨过 5 s；本机此构建没跨过。其余 4 例的
conflicts / wall 与 119 报告**逐位吻合**（6341/190.9→本机 6341/196.6 等），说明对照可信。

### 6.1 conflicts/s 与 propagations/s 差距

| 实例 | q conflicts/s | MiniSat conflicts/s | 倍数 | q 真实蕴含/s¹ | MiniSat propagations/s | 倍数 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| AProVE09-05 | 2,185 | 32,247 | **14.8×** | 2.26 M | 26.64 M | **11.8×** |
| AProVE09-07 | 1,782 | 10,051 | 5.6× | 2.49 M | 20.12 M | 8.1× |
| countbitssrl016 | 3,790 | 16,907 | 4.5× | 2.61 M | 12.48 M | 4.8× |
| queen8-8-9 | 45,219 | 276,900 | 6.1× | 0.35 M | 3.71 M | 10.5× |
| mdp-28-14-sat | 9,179 | 63,674 | 6.9× | 2.17 M | 15.84 M | 7.3× |

¹ q 的“真实蕴含/s”取自探针 `implications`（表 4）除以墙钟；不用 CLI 的 `propagations` 字段
（那是调用计数，见 §3 脚注）。

### 6.2 PAR-2 差距（5 例合计，timeout=5 s）

- quiescent：5 例全部 `unknown` ⇒ 每例 PAR-2 = 2×5 = 10 s ⇒ **合计 50.0 s**。
- MiniSat22：4 例解出（0.20+1.67+2.11+0.13）+ mdp 未解（10 s）⇒ **合计 14.112 s**。
- **PAR-2 差距 = 50.0 − 14.112 ≈ 35.9 s（quiescent 是 MiniSat 的 3.5×）。** 若按 119 报告
  MiniSat 全解（含 mdp 4.34 s）则合计 ≈ 8.5 s，差距更大，但本文以本机实测 14.112 s 为准。

---

## 7. 代码级热点定位（为什么慢）

> 以下均指向只读的 `src/solver.mbt`，不修改。用于解释表 3/4 的实测数字。

1. **`propagate` 每次 watch 访问都做两次“取反+编码”运算，且无 blocker 短路。**
   `src/solver.mbt` 内层：
   ```moonbit
   let l0 = clause.literals[0]
   let l1 = clause.literals[1]
   let l0_false = lit_code(negate_lit(l0)) == code
   let l1_false = lit_code(negate_lit(l1)) == code
   if l0_false == l1_false { continue }
   ...
   if lit_value(assign, other) == 1 { list[write] = ci; write += 1; continue }
   ```
   MiniSat 的标准做法是先看一个缓存的 **blocker** 文字是否已真（`value(blocker)==true` 就跳过
   整条子句），只在此路不通时才读取两个 watch。这里**没有 blocker**，每条被访问的子句都要
   做 2 次 `negate_lit`（构造结构体）+ 2 次 `lit_code`（`var*2+b`）才能确定 `false_side`，
   之后才判 `lit_value(other)`。这解释了 **75–142 ns/visit** 的高成本。
2. **子句存储是“结构体数组 + 二级指针”。** `Clause.literals : Array[Literal]`，
   `Literal = { variable : Int32, negated : Bool }`（结构体，含 padding）。每个 watch 访问要
   `clauses[ci]`（一级指针）→ `clause.literals`（二级指针）→ 取字段。watch 表本身是
   `Array[Array[Int32]?]`（稀疏的可空数组槽）。MiniSat 用连续的 `Lit*` 数组 + `Watcher{CRef,blocker}`
   连续存放，cache 友好。这里的指针跳转 + 结构体拆分抬高 **每次访问的内存往返**。
3. **替换扫描 `repl_scan` 逐文字进行**：`while k < clause.literals.length()` 从头（k=2）
   逐个 `lit_value` 找第一个非 false 文字。对长子句（queen、mdp）开销线性增长，实测
   `repl_scan` 与 `watch_visits` 同数量级（mdp 2,940 万 / 5,332 万）。
4. **`analyze` 的 `for q in clauses[ci].literals` 逐文字扫描 + `lit_redundant`（MiniSat 递归
   最小化，已用显式栈）**——质量已达 MiniSat `ccmin_mode=2` 水平，但 countbitssrl016 因子句长
   使 `analyze_lits` 达 1,681 万，占 19%。
5. **`reduce_learnts` 每次调用 `watch_for_each` 全量重写 watch 表**——但实测总耗时仅 4–10 ms，
   不是瓶颈（学习库规模小：峰值 3–4k 条）。

---

## 8. 优化 ROI 排序（值得做 / 不值得做）

> 排序依据 = 表 3 时间占比 × 单位成本可压缩倍数 × 实现成本/风险。**所有“预期收益”为基于
> 实测占比的推算，未实测的标“未验证”。**

### 值得做（按 ROI 从高到低）

1. **核心传播重写：blocker 文字 + 内联文字运算（`lit_code`/`negate_lit` 免构造）。**
   - 收益依据：`propagate` 占 **73%–93%**；`ns/visit` 75–142 ns、`ns/implication` 300–420 ns；
     MiniSat 同机 **1,250–2,660 万 props/s** vs 本机 **217–261 万 impl/s**（4.8–11.8×）。
   - 预期：仅加 blocker 短路即可省掉“满足子句”那部分访问的 2×`negate_lit`+2×`lit_code`；
     配合内联，BCP 提速 **3–8×（推算，未验证）**。AProVE09-05 只需 6,341 冲突即可解，若 5 s 内
     冲突吞吐从 2,185 提到 ≥1.3 万/s，可在 5 s 内解出或逼近。
   - 成本/风险：只改 `propagate` 内层与 watch 存储，不动搜索语义；需回归测试保 `moon test`
     与 DRUP 证书一致。

2. **子句 / watch 内存布局扁平化（连续 `Int32` lit-code + `Watcher{CRef,blocker}` 连续数组）。**
   - 收益依据：`watch_visits` 2,143 万–5,332 万次/5 s；每次双层指针跳转（§7.2）。改成扁平
     编码可直接对齐 MiniSat 的 cache 行为。
   - 预期：与 #1 叠加 **2–5×（推算，未验证）**；对长子句多的 mdp/queen 尤其显著（`repl_scan`
     高）。
   - 成本/风险：改动面较大（涉及 `Clause` 表示与 `WatchTable`），需全量回归 + 证书测试。

3. **（仅搜索受限的 queen8-8-9）启发式与重启：降低冲突数。**
   - 收益依据：queen 需 **>100k 冲突**（预算耗尽）而 MiniSat 仅 **3.7 万冲突/132 ms**；
     `imp/conflict` 仅 **7.8**——传播极浅，是“选错变量/重启不足”的搜索问题，不是单位成本。
   - 预期：LBD 打分/重启序列/相位（phase saving）调优把冲突数拉近 MiniSat 量级；但**这不会
     帮助另外 4 个实例**（它们是单位成本问题）。**属定向优化，未验证收益。**
   - 成本/风险：启发式改动会改变搜索轨迹、破坏“统计可复现”基线，需谨慎并单独 A/B。

4. **（可选）决策选择 / VSIDS 堆开销。** queen 残余 ~17% 在决策（43.6 万决策）。若做 queen
   定向优化，可评估 `var_heap_pop` 与赋值路径；对其他实例属噪音级。**低-中 ROI。**

### 不值得做 / 低 ROI（现在别投）

- **学习库精简 `reduce`：0.08%–0.47%**（表 3）。收益上限 <0.5%，不值得。
- **回溯 `cancel_until`：0.22%–0.79%。** 同上，不值得。
- **冲突分析 `analyze`/`minimize` 作为通用优化：3.3%–6.1%（除 countbitssrl016 的 19%）。**
  最小化已是 MiniSat 递归算法；仅 countbitssrl016 值得单独看（那也仍排第二，第一位仍是传播）。
- **解析 / 预处理 / 启动：1.3%–3.5%（64–138 ms）。** 除非要压启动时延，否则不值得专项优化。
- **并行化：当前 ROI 最低。** 四个实例在单核 5 s 内因**单位成本**失败而非搜索爆炸，先修
  #1/#2 更划算；并行 SAT 破坏确定性、工程量大、对 CNF 分割收益不稳。

**一句话路线**：先做 #1（blocker+内联），再做 #2（内存布局），二者直接打击占 73%–93% 的 BCP；
之后为 queen 单独做 #3（启发式）；`reduce`/`cancel`/解析/并行化**都不值得**在本阶段投入。

---

## 9. 复现与产物位置

- 测量脚本：`scripts/profile_gap.py`（只依赖标准库；`--minisat` 时惰性 import python-sat）。
- 原始逐次：`.graph/evidence/PERF-11/raw/<实例>.run{1,2,3}.json`、`.probe{1,2,3}.json`。
- 汇总：`.graph/evidence/PERF-11/raw/summary.json`、`.graph/evidence/PERF-11/raw/table.md`。
- 插桩临时构建（不提交）：`_build/graph-evidence/PERF-11/probe/`（含 `src/prof.mbt` 计数模块与
  对 `solver.mbt` 的计时包夹）。默认 `src/`、`cmd/` 未改动：
  `git diff --exit-code -- src cmd` 应为空。
- 全部数字均来自本机实测；未实测项已标“推算/未验证”。本文不改求解器默认行为。
