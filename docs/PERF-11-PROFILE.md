# PERF-11：5 个差距实例的性能剖面与瓶颈定位（复核修订版）

> 范围：对 `AProVE09-05 / AProVE09-07 / countbitssrl016 / queen8-8-9 / mdp-28-14-sat`
> 五个固定差距实例做可复现测量与性能剖析，定位“quiescent 在 5 s 内未解”的单位冲突成本与
> 搜索效率差距，产出按 ROI 排序的优化清单，并给出对 `solved≥27` 的定量预期贡献。
> 本文只读 `src/`、`cmd/`、`scripts/`、`docs/`、119 清单；不改默认行为，不改求解器。
> 本修订版按复核意见修正口径：release/probe 分开聚合、mdp 未解如实记录、传播量级纠正、
> 去掉 ELS 归因与“逐位一致”表述、补充分配代理与解析底噪原始日志。

## 0. 结论摘要（先给答案）

1. **瓶颈是单位冲突成本，不是搜索规模（4/5 例；mdp 另需搜索改进）。** AProVE09-05/07、
   countbitssrl016 三例在 5 s 内只跑到 0.87 万–1.79 万冲突，MiniSat22 用 0.63 万–3.57 万冲突
   就解出来了；mdp-28-14-sat 在 5 s 内跑到 4.4 万冲突，MiniSat22 **同样未解**（5 s 内 30 万+
   冲突，被打断）。**MiniSat22 在这 5 例中是“4 例解出 + mdp 未解”。** 对已解出的样本，
   quiescent 的**每冲突耗时是 MiniSat 的 4.7–14.1 倍**。
2. **时间几乎全在 BCP（传播）里。** 传播（`propagate`）占墙钟 **73%–93%**（见表 3）。单次
   watch 访问成本 **83–146 ns**、单次真实蕴含成本 **~318–439 ns**；MiniSat 传播吞吐
   **1,222–2,517 万 props/s**，quiescent 真实蕴含吞吐 **206–243 万 impl/s**，差 **5.0–11.4 倍**。
3. **watch 扫描 + 替换扫描是传播内部的主成本。** 5 s 内 watch 访问 **2,144 万–5,077 万次**，
   替换扫描（`repl_scan`）**1,080 万–2,808 万次**（表 3）。这对应 `Clause.literals`
   （`Array[Literal{variable:Int32,negated:Bool}]`）的双层指针跳转与逐文字运算。
4. **冲突分析、学习库精简、回溯、解析不是主要成本**（countbitssrl016 的 analyze 例外，占
   19.4%）。`reduce` 仅 **0.08%–0.45%**，`cancel` **0.2%–0.7%**，解析+预处理+启动底噪
   **19–91 ms（约 0.4%–1.8% 墙钟）**。
5. **queen8-8-9 是“搜索 + 单位成本”共同作用。** 它在 ~2.39 s 内打满 100k 冲突预算仍未解，
   MiniSat 只要 3.7 万冲突 / 144 ms。其 `implications/conflict` 仅 **7.8**（传播极浅），单位
   watch 成本反而是五例最低（83 ns），但长子句多、`repl_scan/watch_visits` 达 0.79，且受
   **冲突预算而非墙钟**约束——单纯提速 BCP 不能让它跨线，需要“提高有效冲突预算/改进搜索”。
6. **ROI 排序（值得 → 不值得）**：①核心传播重写（blocker + 内联文字运算）≫ ②子句/内存布局
   扁平化（连续 Int32）> ③（仅 queen 类）搜索/重启/预算 > ④（可选）决策堆；**精简、回溯、
   解析、并行化均属低 ROI，现在不建议投入**。ROI 详见第 8 节；对 `solved≥27` 的推算见第 9 节；
   复现与证据见第 10 节。

---

## 1. 机器、工具链、命令

| 项目 | 值 |
| --- | --- |
| 操作系统 | Windows 11 Home China 10.0.26100（x86_64） |
| 平台串 | `Windows-11-10.0.26100-SP0` |
| MoonBit | 仓库现有工具链，`moon build --target native --release` 无报错 |
| 目标 / 版本 | native / release；项目 `0.9.1`，CLI `--version` = `quiescent 0.9.1` |
| Release CLI SHA-256 | `1265fb84a1f24a9e85f9546b6ae72c4881abc2c60458fe035bba7af9bfbe706c` |
| Probe CLI SHA-256（临时插桩） | `0f4668c9b67d0e781d57c55450fb20218094a69144fbfdf492bfe12bb5628fac` |
| python-sat | `1.9.dev25`（`Minisat22` 可用） |
| 固定清单 SHA-256 | `c57b82522a442e9fe1299c5f0c497d80ab23b9cfb76c41d97f36b72e6d0e68d2` |
| 实例缓存 | `%LOCALAPPDATA%/quiescent-sat-competition`（`QUIESCENT_INDUSTRIAL_CACHE` 可覆盖） |
| 测量时间 | 2026-12-06T23:14:34+0800 |

命令：

```bash
moon build --target native --release

# 5 例主测量（release，3×）+ 剖面（probe，3×）+ 解析底噪（budget=0，3×）+ MiniSat22 对照
python scripts/profile_gap.py \
  --reps 3 --budget 100000 --timeout-ms 5000 \
  --probe-cli "./_build/graph-evidence/PERF-11/probe/_build/native/release/build/cmd/main/main.exe" \
  --minisat
```

> **方法透明**：`scripts/profile_gap.py` 读取固定清单、逐例校验字节数与 SHA-256、调用 CLI、
> **release 与 probe 分开聚合**（表 1 只用 release 3 次；probe 单独成表）、输出 JSON/表格；
> `--probe-cli` 采插桩计数、`--minisat` 追加 MiniSat22 对照。逐次原始运行：
> `.graph/evidence/PERF-11/raw/<实例>.run{1,2,3}.json`、`.probe{1,2,3}.json`、
> `.floor{1,2,3}.json`；汇总 `summary.json` / `table.md`。

---

## 2. 固定实例与 SHA-256（本地缓存逐例校验通过）

| 实例 | 变量 | 子句 | 字节 | SHA-256 |
| --- | ---: | ---: | ---: | --- |
| AProVE09-05.cnf | 14,685 | 49,510 | 818,925 | `7ce0e029f83e816caeab71325c992cb58564f3719baaacee937b530405056e29` |
| AProVE09-07.cnf | 8,567 | 28,936 | 452,577 | `4ba804b55ba4177742b383f5af38c14075003d4f4146ada40f5f1c7c9ced9af0` |
| countbitssrl016.cnf | 4,567 | 13,652 | 194,472 | `447c60d484d6d5695be4c5d49b4d8e99911f0f23cd9b35f5085c09fcf5795263` |
| queen8-8-9.cnf | 256 | 6,744 | 222,287 | `ef49b6346c44d15437f47eb0a3d468164964d2a7f516dcef625f333d19d86613` |
| mdp-28-14-sat.cnf | 792 | 4,386 | 68,960 | `36033ba18998469176f2e656c2cb595d9dba4ad9affd81acec7416625c8948dd` |

`profile_gap.py` 每次运行都重算字节数与 SHA-256，任一不符即中止。

---

## 3. 原始测量：release CLI，budget=100000，timeout=5 s，3 次（release-only 中位数）

表 1（**仅 release 3 次**，中位数；status 三次一致，均为 `unknown`）：

| 实例 | status | conflicts | propagations¹ | decisions | restarts | wall_ms(中位) | wall 范围 | RSS KB | conflicts/s |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- | ---: | ---: |
| AProVE09-05.cnf | unknown | 11,009 | 36,905 | 25,895 | 94 | 5,099.2 | 5061.9–5129.7 | 8,368 | 2,159 |
| AProVE09-07.cnf | unknown | 8,705 | 21,842 | 13,136 | 42 | 5,134.6 | 5083.5–5159.6 | 8,256 | 1,695 |
| countbitssrl016.cnf | unknown | 17,921 | 51,566 | 33,644 | 121 | 5,077.8 | 5061.0–5092.9 | 8,360 | 3,529 |
| queen8-8-9.cnf | unknown | 100,001 | 536,545 | 436,543 | 674 | 2,385.8 | 2350.2–2427.2 | 7,756 | 41,915 |
| mdp-28-14-sat.cnf | unknown | 44,033 | 91,217 | 47,183 | 124 | 5,050.0 | 5017.9–5073.9 | 8,336 | 8,719 |

¹ **口径纠正**：CLI 的 `propagations` 字段**不是**逐文字传播次数，而是 BCP 定点计算的**调用
次数**，逐次运行恒等于 `decisions + conflicts + 1`（取整数值可验：`25895+11009+1=36905`、
`33644+17921+1=51566`、`436543+100001+1=536545`、`47183+44033+1=91217`）。真实逐文字传播
（表 3 `implications`）比它大 **AProVE09-05 ≈305×、AProVE09-07 ≈546×**（AProVE09-05：1,124 万
vs 3.7 万；其余实例约 1.45×–239×，queen 传播极浅仅 ≈1.45×）。**不要用 `propagations/conflict`
判断传播效率**（会得到接近 3 的假象）。

### 3.1 与 `docs/PUBLIC-BENCHMARKS-INDUSTRIAL-119.md` 的对照及差异解释

既有 119 报告是 **`v0.9.0-rc1`**（CLI SHA `8adfc179…`）的结果；本次是 **`v0.9.1`**
（CLI SHA `1265fb84…`）。

| 实例 | 119报告 conflicts | 本次 conflicts | 119报告 wall_ms | 本次 wall_ms | 说明 |
| --- | ---: | ---: | ---: | ---: | --- |
| AProVE09-05 | 7,937 | 11,009 | 5,069.2 | 5,099.2 | 墙钟超时封顶，冲突数随吞吐/轨迹浮动 |
| AProVE09-07 | 7,169 | 8,705 | 5,037.1 | 5,134.6 | 同上 |
| countbitssrl016 | 16,385 | 17,921 | 5,028.4 | 5,077.8 | 同上 |
| queen8-8-9 | 100,001 | 100,001 | 2,445.6 | 2,385.8 | 冲突预算封顶，**冲突数一致**；墙钟有版本/机器差异 |
| mdp-28-14-sat | 38,145 | 44,033 | 5,092.5 | 5,050.0 | 墙钟超时封顶，漂移 |

差异解释：`timeout=5 s` 是墙钟封顶，**墙钟才是被控量（≈5 s）**，冲突数只是“5 s 内跑了多少”
的派生量，随版本（`v0.9.0-rc1`→`v0.9.1`）与机器负载浮动；`v0.9.1` 相对 `v0.9.0-rc1` 期间
合入了 **`b1aff42 perf(solver): index watch lists by literal code`（watch 表改为按文字 code
直接索引）**，并保持 `inprocessing` 与学习库硬上限**默认关闭**；配合**单次运行方差**（超时类
实例每次冲突数可差 10%+）即可解释上表偏差。**（此前把差异归因于 ELS 是错的：ELS 未进 main，
`fc54575` 只合入了文档。）** queen 由冲突预算封顶，故两版本冲突数一致，但墙钟仍因机器/版本
有差异（2445.6 vs 2385.8），**不能称“逐位一致”**。RSS 均 7.8–8.4 MB（MoonBit 运行时基线为主）。

---

## 4. 剖面方法与平台（明确标注）

- **平台**：Windows 11 x86_64。**本机无** Linux `perf`、`valgrind/callgrind`；`wsl -l -v`
  显示**未安装任何 Linux 发行版**，WSL 路线不可用 ⇒ 无法采样/调用图剖析。
- **采用：代码级计时探针 + 统计计数器**，仅在**临时构建**中插入，**不入默认构建、不提交**：
  - 计时：`@bench.monotonic_clock_start/end`（native 单调微秒），在 `search()` 主循环对
    `propagate`、`analyze`、`minimize`、`SearchState::reduce`、`cancel_until` 包夹计时。
  - 计数：`watch_visits`（子句下标访问）、`watch_lists`（非空 watch 列表遍历）、`repl_scan`
    （替代 watch 的逐文字扫描）、`implications`（`trail.push`）、`prop_conflicts`、
    `analyze_lits`。
  - **分配代理（新增）**：`watch_appends`（`add_watch` 每次列表追加，反映 watch 列表分配/搬迁
    压力）、`watch_grows`（`WatchTable::grow` 扩容次数）、`cancel_calls`；学习子句分配用
    `learnt_clauses`/`peak_learnt_clauses`（CLI 统计）作代理。
  - 产物：`_build/graph-evidence/PERF-11/probe/`（插桩源码副本 + 独立构建，`PROF {...}` 打 stderr）。
- **探针开销**（probe 与 release 同机同参 3×，由本次原始日志算得）：墙钟偏移约 **−0.3%～+2.3%**
  （逐例 −0.30%～+2.26%；queen +2.26% 最高，AProVE09-07 −0.30%），冲突数与 release 同分布。
  **探针不改变瓶颈相对占比。**
- 覆盖：要求“至少 3 个”，实际**做满 5 个**实例的完整阶段拆分。

---

## 5. 热点排序（时间分布，证据 = 表 2/3）

表 2：阶段耗时（probe 中位数，ms）与占 **probe 墙钟**比例。`analyze` 含 `minimize`。

| 实例 | probe 墙钟 | propagate | 占比 | analyze | 占比 | ├ minimize | reduce | 占比 | cancel | 占比 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| AProVE09-05 | 5,100 | 4,713.5 | **92.4%** | 171.5 | 3.4% | 79.1 | 9.6 | 0.19% | 37.8 | 0.7% |
| AProVE09-07 | 5,119 | 4,756.9 | **92.9%** | 226.9 | 4.4% | 83.3 | 4.2 | 0.08% | 31.7 | 0.6% |
| countbitssrl016 | 5,079 | 3,916.8 | **77.1%** | 984.0 | **19.4%** | 484.9 | 5.5 | 0.11% | 37.4 | 0.7% |
| queen8-8-9 | 2,440 | 1,779.8 | **73.0%** | 140.7 | 5.8% | 26.5 | 11.0 | 0.45% | 10.6 | 0.4% |
| mdp-28-14-sat | 5,064 | 4,582.7 | **90.5%** | 314.3 | 6.2% | 74.0 | 7.6 | 0.15% | 11.4 | 0.2% |

表 3：传播内部计数与单位成本（probe 中位数；watch/conf、imp/conf 的**分母为 probe 冲突中位**，如 AProVE09-05 用 10,753 得 3,012）。

| 实例 | watch_visits | repl_scan | implications | watch/conf | imp/conf | repl/watch | ns/visit | ns/implication |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| AProVE09-05 | 32,388,373 | 10,800,961 | 11,244,501 | 3,012 | 1,046 | 0.33 | 145.5 | 419.2 |
| AProVE09-07 | 36,556,101 | 13,315,919 | 11,922,921 | 4,327 | 1,411 | 0.36 | 130.1 | 399.0 |
| countbitssrl016 | 38,529,403 | 15,130,780 | 12,329,859 | 2,120 | 678 | 0.39 | 101.7 | 317.7 |
| queen8-8-9 | 21,437,377 | 16,930,211 | 778,082 | 214 | 7.8 | 0.79 | 83.0 | 2,287.5 |
| mdp-28-14-sat | 50,774,724 | 28,083,877 | 10,433,708 | 1,153 | 237 | 0.55 | 90.3 | 439.2 |

热点排序（跨实例）：

1. **传播 / watch 扫描（`propagate`）——73%–93%，绝对第一。** 主工作是 `watch_visits`
   2,144 万–5,077 万次；`repl_scan` 1,080 万–2,808 万次。mdp、queen 的 `repl/watch` 达
   0.55/0.79，说明长子句频繁搬迁。单次 watch 访问 83–146 ns、单次蕴含 318–439 ns（queen 因
   蕴含极少，`ns/implication` 达 2,288）。
2. **冲突分析 `analyze`（含递归最小化）——3.4%–6.2%，countbitssrl016 例外 19.4%。**
   countbitssrl016 子句长，`analyze_lits` ≈ **1,594 万**（本次 probe 中位；同一实例超时运行冲突
   数 1.79 万–1.92 万浮动，另一次运行测得 1,685 万，故约 **1,594–1,685 万**），是第二热点。
   `minimize`（MiniSat 递归最小化）单独占 1.1%–9.5%。
3. **决策选择 / VSIDS 堆 / 重启簿记——残余约 2%–17%。** queen 残余约 **17%**：插桩调用总数
   **>70 万次**（propagate 53.65 万 + analyze 10.00 万 + cancel_until 10.07 万 = 73.7 万），
   其 43.6 万决策使决策取堆 + 赋值占比显著。
4. **学习库精简 `reduce`——0.08%–0.45%。** 可忽略。
5. **回溯 `cancel_until`——0.2%–0.7%。** 可忽略。
6. **解析 / 预处理 / 启动——底噪 19–91 ms（约 0.4%–1.8% 墙钟）。** 见 5.1。

### 5.1 解析 / 预处理 / 启动底噪（release，budget=0，3 次；原始日志已存）

`solve --budget 0` 只做“进程启动 + 解析 DIMACS + 预处理 + 根层传播”即返回：

| 实例 | 底噪 ms（3 次） | 中位 | 占 5 s |
| --- | --- | ---: | ---: |
| AProVE09-05 | 86.6 / 90.5 / 90.5 | 90.5 | 1.8% |
| AProVE09-07 | 76.5 / 58.1 / 68.9 | 68.9 | 1.3% |
| countbitssrl016 | 39.2 / 30.9 / 33.5 | 33.5 | 0.7% |
| queen8-8-9 | 45.5 / 32.1 / 32.1 | 32.1 | 1.3% |
| mdp-28-14-sat | 28.7 / 19.1 / 19.1 | 19.1 | 0.4% |

原始逐次 JSON：`.graph/evidence/PERF-11/raw/<实例>.floor{1,2,3}.json`（并已复制到
`_build/graph-evidence/PERF-11/raw/`）。

### 5.2 分配代理（观察到的分配压力）

| 实例 | watch_appends | watch_grows | cancel_calls | peak_learnt(release中位) | learnt_clauses(release中位) |
| --- | ---: | ---: | ---: | ---: | ---: |
| AProVE09-05 | 3,322,151 | 0 | 10,842 | 3,592 | 11,008 |
| AProVE09-07 | 4,903,290 | 0 | 8,490 | 1,732 | 8,704 |
| countbitssrl016 | 3,032,906 | 0 | 18,298 | 2,078 | 17,920 |
| queen8-8-9 | 4,354,261 | 0 | 100,674 | 1,746 | 100,000 |
| mdp-28-14-sat | 6,674,544 | 0 | 44,156 | 5,971 | 44,032 |

说明：`watch_appends` 是 5 s 内对 watch 列表的**追加次数**（含初始装载每条子句 2 次 + 每次搬迁
1 次），是 watch 列表分配/搬迁压力的直接代理；`watch_grows` 全为 0（`max_var` 固定，watch 表
一次性按 `2*max_var+2` 分配，不再扩容）——这也说明**慢不在 watch 表扩容**，而在**每次访问的
子句读取与搬迁**。mdp 峰值学习子句本次 5,971（另一次运行 6,439），量级 ~6k。

---

## 6. MiniSat22 同机同 5 s 对照（含 PAR-2 差距）

方法：同机、同 pysat `1.9.dev25` 的 `Minisat22`，`use_timer=True` +
`solve_limited(expect_interrupt=True)` 配合 5 s 定时线程中断（该绑定**无** `time_budget=`）。

表 4（MiniSat22）：

| 实例 | status | conflicts | propagations | wall_ms | conflicts/s | propagations/s | PAR-2 s |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| AProVE09-05 | sat | 6,341 | 5,239,115 | 208.1 | 30,470 | 25,174,751 | 0.21 |
| AProVE09-07 | sat | 16,771 | 33,568,817 | 1,700.8 | 9,860 | 19,736,645 | 1.70 |
| countbitssrl016 | unsat | 35,699 | 26,352,764 | 2,156.9 | 16,551 | 12,217,727 | 2.16 |
| queen8-8-9 | sat | 37,105 | 496,542 | 143.6 | 258,383 | 3,457,698 | 0.14 |
| mdp-28-14-sat | unknown* | 301,606 | 76,646,730 | 5,013.4 | 60,160 | 15,288,444 | 10.0 |

`*` mdp-28-14-sat 在本机 5 s 内**未解**（被打断于 301,606 冲突）。这与 119 报告 “MiniSat22 sat /
260,640 冲突 / 4,342 ms” 不一致——**按实测如实标注**：该实例处于 5 s 边界，胜负对编译/浮点/
堆序敏感（**此为未验证推测**）；本机此构建没跨过。其余 4 例 conflicts 与 119 报告一致
（6,341/16,771/35,699/37,105），wall 同量级，说明对照可信。

### 6.1 conflicts/s 与真实传播吞吐差距

| 实例 | q conflicts/s | MiniSat conflicts/s | 倍数 | q 真实蕴含/s¹ | MiniSat propagations/s | 倍数 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| AProVE09-05 | 2,159 | 30,470 | **14.1×** | 2.20 M | 25.17 M | **11.4×** |
| AProVE09-07 | 1,695 | 9,860 | 5.8× | 2.33 M | 19.74 M | 8.5× |
| countbitssrl016 | 3,529 | 16,551 | 4.7× | 2.43 M | 12.22 M | 5.0× |
| queen8-8-9 | 41,915 | 258,383 | 6.2× | 0.32 M | 3.46 M | 10.8× |
| mdp-28-14-sat | 8,719 | 60,160 | 6.9× | 2.06 M | 15.29 M | 7.4× |

¹ q 的“真实蕴含/s”取自探针 `implications`（表 3）÷ 墙钟；不用 CLI 的 `propagations` 字段（那是
调用计数，见 §3 脚注）。**关于“每万冲突的真实传播量”**：`implications/conflict` = **7.8–约 1,411**
（分母为 probe 冲突中位；超时运行波动约 1,370–1,411），即每 1 万冲突约 **7.8 万–约 1,410 万次**
真实传播（此前写的“几百次”是错的，已按此改正）。

### 6.2 PAR-2 差距（5 例，timeout=5 s）

- quiescent：5 例全部 `unknown` ⇒ 每例 PAR-2 = 10 s ⇒ **合计 50.0 s**。
- MiniSat22：4 例解出（0.21+1.70+2.16+0.14）+ mdp 未解（10 s）⇒ **合计 14.21 s**。
- **PAR-2 差距 = 50.0 − 14.21 ≈ 35.8 s（quiescent 是 MiniSat 的 3.5×）。**

---

## 7. 代码级热点定位（为什么慢）

> 均指向只读 `src/solver.mbt`，不修改；用于解释表 2/3 的实测数字。

1. **`propagate` 每次 watch 访问都做两次“取反+编码”，且无 blocker 短路。**
   ```moonbit
   let l0 = clause.literals[0]
   let l1 = clause.literals[1]
   let l0_false = lit_code(negate_lit(l0)) == code
   let l1_false = lit_code(negate_lit(l1)) == code
   if l0_false == l1_false { continue }
   ...
   if lit_value(assign, other) == 1 { list[write] = ci; write += 1; continue }
   ```
   MiniSat 先用缓存的 **blocker** 文字判“已真则跳过”，不通才读两个 watch。这里**无 blocker**，
   每条被访问子句都要 2 次 `negate_lit`（构造结构体）+ 2 次 `lit_code`（`var*2+b`）才能定
   `false_side`，再判 `lit_value(other)`——解释 **83–146 ns/visit** 的高成本。
2. **子句存储“结构体数组 + 二级指针”。** `Clause.literals : Array[Literal]`，
   `Literal = {variable:Int32, negated:Bool}`（含 padding）。每次访问 `clauses[ci]`（一级）→
   `clause.literals`（二级）→ 取字段；watch 表 `Array[Array[Int32]?]`（稀疏可空槽）。MiniSat 用
   连续 `Lit*` + `Watcher{CRef,blocker}`，cache 友好。
3. **替换扫描 `repl_scan` 逐文字**：`while k < clause.literals.length()` 从头（k=2）找首个非
   false 文字，对长子句（queen/mdp）线性增长，实测与 `watch_visits` 同数量级。
4. **`analyze` 逐文字扫描 + `lit_redundant`（MiniSat 递归最小化，已用显式栈）** 质量已达
   MiniSat `ccmin_mode=2`，但 countbitssrl016 因子句长 `analyze_lits` 达 1,594 万、占 19.4%。
5. `reduce_learnts` 每次 `watch_for_each` 全量重写 watch 表，但实测总耗时仅 4–11 ms（学习库
   峰值 ~2k–6k 条），**非瓶颈**。

---

## 8. 优化 ROI 排序（值得做 / 不值得做）

> 依据 = 表 2 时间占比 × 单位成本可压缩倍数 × 实现成本/风险；收益为基于实测占比的**推算**，
> 未实测者标“未验证”。

### 值得做（ROI 从高到低）

1. **核心传播重写：blocker + 内联文字运算（免构造 `negate_lit`/`lit_code`）。**
   - 依据：`propagate` 占 **73%–93%**；`ns/visit` 83–146 ns；MiniSat **1,222–2,517 万 props/s**
     vs 本机 **206–243 万 impl/s**（5.0–11.4×）。
   - 预期：仅加 blocker 短路即免掉“满足子句”访问的 2×`negate_lit`+2×`lit_code`；配合内联，
     BCP 提速 **3–8×（推算，未验证）**。用 Amdahl 折算端到端（见 §9）。
   - 成本/风险：只改 `propagate` 内层与 watch 存储，不动搜索语义；需回归测试 + DRUP 证书一致。

2. **子句 / watch 内存布局扁平化（连续 `Int32` lit-code + `Watcher{CRef,blocker}` 连续数组）。**
   - 依据：`watch_visits` 2,144 万–5,077 万次/5 s；每次双层指针跳转（§7.2）。`watch_grows=0`
     说明瓶颈是**每次访问的读取/搬迁**，不是扩容。
   - 预期：与 #1 叠加 **2–5×（推算，未验证）**；对长子句多的 mdp/queen 更显著。
   - 成本/风险：改动面较大（`Clause`/`WatchTable`），需全量回归 + 证书测试。

3. **（仅 queen 类搜索受限实例）提高有效冲突预算 / 改进搜索（重启用 LBD/相位、或放宽预算）。**
   - 依据：queen 需 **>100k 冲突**（预算耗尽）而 MiniSat 仅 **3.7 万冲突/144 ms**；
     `imp/conflict` 仅 **7.8**（传播极浅）；受**冲突预算**而非墙钟约束，**单纯提速 BCP 不能跨线**。
   - 预期：搜索/预算调整把 queen 拉进可解区；**不帮助** 3 个单位成本实例（AProVE09-05/07、
     countbitssrl016）；mdp 因 MiniSat 亦未解、BCP 容量/预算共同作用，亦非单纯搜索可解。
     **定向、未验证收益。**
   - 成本/风险：改搜索轨迹会破坏“统计可复现”基线，需单独 A/B。

4. **（可选）决策选择 / VSIDS 堆开销。** queen 残余 ~17% 在决策（43.6 万决策、>70 万次插桩
   调用）。若做 queen 定向优化可评估 `var_heap_pop`/赋值路径；对其他实例属噪音级。**低–中 ROI。**

### 不值得做 / 低 ROI（现在别投）

- **学习库精简 `reduce`：0.08%–0.45%。** 收益上限 <0.5%，不值得。
- **回溯 `cancel_until`：0.2%–0.7%。** 同上。
- **冲突分析 `analyze`/`minimize` 作为通用优化：3.4%–6.2%（除 countbitssrl016 的 19.4%）。**
  最小化已是 MiniSat 递归算法；仅 countbitssrl016 值得单独看，且仍排第二。
- **解析 / 预处理 / 启动：19–91 ms（0.4%–1.8%）。** 除非压启动时延，否则不专项优化。
- **并行化：当前 ROI 最低。** 3 个单位成本实例（AProVE09-05/07、countbitssrl016）与 mdp（MiniSat
  亦未解，BCP 容量/预算共同作用）在单核 5 s 失败/未解，先修 #1/#2 更划算；并行 SAT 破坏确定性、
  工程量大、对 CNF 分割收益不稳。

**路线**：先做 #1（blocker+内联）、再做 #2（内存布局），直接打击占 73%–93% 的 BCP；之后为
queen 单独做 #3；`reduce`/`cancel`/解析/并行化本阶段**都不值得**投入。

---

## 9. 契约 4：对 `solved≥27` 的定量预期贡献（**推算与假设，未实测**）

设 BCP 提速 `f` 倍、其余阶段不变、搜索轨迹（按冲突计）不变。因传播占比 `p`（表 2），
Amdahl 折算的**5 s 内可达冲突量倍率** `m(f)=1/(p/f+(1−p))`，对每个实例求 `C5s×m`：

| 实例 | C5s(测) | p | f=3 → m / 容量 | f=5 → m / 容量 | MiniSat 解出冲突（乐观下界代理） | 条件判断 |
| --- | ---: | ---: | --- | --- | ---: | --- |
| AProVE09-05 | 11,009 | 0.924 | 2.60 / 28.6k | 3.83 / 42.2k | 6,341 | f≥3 大概率跨线 |
| AProVE09-07 | 8,705 | 0.929 | 2.63 / 22.9k | 3.89 / 33.9k | 16,771 | f≥3 大概率跨线 |
| countbitssrl016 | 17,921 | 0.771 | 2.06 / 36.9k | 2.61 / 46.8k | 35,699 | f≈3 边缘、f=5 大概率跨线 |
| mdp-28-14-sat | 44,033 | 0.905 | 2.52 / 111k | 3.62 / 159k | 未解(>301k) | BCP 单杠杆**不足**（容量 < MiniSat 已跑量） |
| queen8-8-9 | 100,001(预算) | 0.730 | — | — | 37,105 | **预算受限，BCP 提速不增预算，不跨线** |

**假设与限制（务必连同结论一起读）**：
- quiescent **自身的所需冲突数 `C_req` 未测**（它从未解出这些实例）；上表“MiniSat 解出冲突”
  只是**乐观下界代理**——quiescent 的搜索通常需要**更多**冲突，故上表判断是**乐观上界**。
- 跨线条件严格说是 `C_req(quiescent) ≤ C5s×m(f)`；`C_req` 未知，表中用 MiniSat 冲突作代理，
  必然高估跨线概率。
- `C5s` 为超时运行实测（每次可差 10%+）；`p` 取自 probe。

**对 solved≥27 的推算**：在**乐观假设**（`C_req` 接近 MiniSat）下，BCP 提速 **f≈5** 可使本组
5 例中的 **AProVE09-05、AProVE09-07、countbitssrl016 这 3 例跨线**；mdp 因 MiniSat 自身也未解、
BCP 容量不足以补齐差距，**单靠 BCP 不跨线**；queen 预算受限、需搜索/预算调整（可能再 +1）。
即**本组乐观可回收约 3 例（+可能 1 例靠搜索）**。对全 119 的 `solved≥27`：本报告只测了这 5 例，
**无法直接外推到整集**——需对当前 **97 个未解实例**（22/119 已解；若达到 27/119，则剩余 92 个
未解）做同类剖面与 Amdahl 折算后，才能给出整集 `solved≥27` 的可靠定量预期；当前只能说“传播
重写针对的是‘需要较多冲突但被单位成本拖到超时’
这一类，是回收已解差距的主力杠杆，搜索类实例需另配启发式”。**以上均为推算，未做全量实跑验证。**

---

## 10. 复现与证据位置

- 脚本：`scripts/profile_gap.py`（仅标准库；`--minisat` 时惰性 import python-sat）。
- 原始逐次（`.graph/`，gitignore）：`.graph/evidence/PERF-11/raw/<实例>.{run,probe,floor}{1,2,3}.json`、
  `summary.json`、`table.md`。
- **剖面原始日志副本（契约 6，`_build/`，不入库）**：`_build/graph-evidence/PERF-11/raw/`
  （release/probe/floor 全部逐次 JSON + `summary.json` + `table.md`）、
  `_build/graph-evidence/PERF-11/run.log`（运行日志）、
  `_build/graph-evidence/PERF-11/budget0-floor.log`（解析底噪原始输出）、插桩源码与构建
  `_build/graph-evidence/PERF-11/probe/`。
- **提交谱系**：PERF-11 复核修订落点提交 `db60ea9`（其父提交 `64b4f50`），内容为
  `db60ea9^..db60ea9` 的两个文件（`docs/PERF-11-PROFILE.md`、`scripts/profile_gap.py`）；
  其后的口径修补仅改 `docs/PERF-11-PROFILE.md`（单文件提交）。
- 默认 `src/`、`cmd/` 未改动：`git diff --exit-code -- src cmd` 为空。
- 全部数字来自本机实测；未实测项已标“推算/未验证”。本文不改求解器默认行为。
