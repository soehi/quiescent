# 实测基准

本文记录 Quiescent 在 Windows 上的版本间实测。耗时包含进程启动、解析、求解及输出。重复测量脚本为 [`scripts/bench_solver.py`](../scripts/bench_solver.py)，运行方式：

```powershell
moon build --target native --release
python -I -B scripts/bench_solver.py --runs 10
```

脚本生成标准 PHP(8,7) 到忽略的 `_build/`，对每个内置/生成 CNF 重复运行；第一轮作为预热丢弃，校验退出码和统计一致性后报告中位数。数字仍是本机小型回归集结果，不等同公开工业基准。

## 当前开发版与 0.2.0 对照（0.3.0 阶段快照）

在下表所列的同一台机器、同一 MoonBit 工具链上，使用 `717fc96` 构建旧版 debug，使用当前源码分别构建新版 debug 和 release。每个用例交错运行三个二进制各 10 次，舍去各自第一次，取后 9 次进程墙钟中位数。每次均校验退出码，同一二进制的求解统计在各次运行中一致。普通 CLI 模式不生成证书。旧版 release 在本机启动崩溃，因此同构建模式对照使用 debug 两列。

| 用例 | 结果 | 0.2.0 debug | 当前 debug | 当前 release | 旧版 → 新版冲突数 |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| 8 皇后 | SAT | 17.74 ms | 14.85 ms | 15.46 ms | 13 → 18 |
| 数独 `examples/solved.sudoku` | SAT | 36.10 ms | 35.50 ms | 32.21 ms | 0 → 0 |
| 随机 3-SAT 100v/426c seed=12345 | SAT | 26.61 ms | 23.96 ms | 17.16 ms | 208 → 234 |
| PHP(7,6) | UNSAT | 107.98 ms | 45.10 ms | 26.46 ms | 2,037 → 834 |
| PHP(8,7) | UNSAT | — | — | 249.13 ms | — → 10,643 |
| 10,000 变量单元传播链（stdin） | SAT | 81.82 ms | 67.38 ms | 36.79 ms | 0 → 0 |

传播链用 `p cnf 10000 10000` 作头部，接 `1 0` 和 `-i (i+1) 0`（`i` 从 1 到 9,999），使用 `solve -`。它衡量读取、解析和根层传播路径，搜索决策数为零。PHP(8,7) 为 8 洞 9 鸽、56 变量 204 子句，当前 native release 在默认 10 次脚本运行中（首轮预热丢弃、后 9 次取中位数）耗时约 247.64 ms，统计为 13,188 决策、23,832 传播、10,643 冲突、存活学习子句峰值 1,806。三个样例的进程峰值常驻内存（CLI 的 `c memory peak_rss_kb=` 行）约为 7.4 MB、7.4 MB、7.5 MB，主要来自 MoonBit 运行时基线，不是大实例外推依据。PHP(7,6) 的当前 release 证书经独立检查，验证了 834 条添加（含空子句）及 444 条删除。下表是加入递归子句最小化之前的快照；0.4.0 的 PHP(7,6) 冲突为 641，公开实例数据见第 8 节。Windows native release CLI 可运行，编译器生成的 native release 黑盒测试驱动仍有 `0xC0000005`，native debug 和 `wasm-gc` release 测试通过。

以下保留 **0.2.0 历史数据**。

## 1. 固定环境

| 项目 | 值 |
| --- | --- |
| 操作系统 | Windows 11 Home China 10.0.26100 |
| CPU | Intel(R) Core(TM) i7-14650HX |
| 内存 | 16 GB |
| MoonBit | moon 0.1.20261126（ccd306a） |
| 编译器 | moonc v1.0.0-rc1+3c0520448（2026-11-26） |
| 目标 | native |
| 构建模式 | **debug**（`moon build`；`moon run cmd/main` 默认） |
| 项目版本 | 0.2.0 |
| 时钟 | Python 3.13 `time.perf_counter()`，进程墙钟，含约 10–20 ms 进程启动 |

### 关于 release

0.2.0 和 0.1.3 的 native release CLI 在本机启动时触发 `0xC0000005`，因此以下历史耗时使用 native debug。当前开发版的 release 结果见上表。

## 2. 方法

- 使用 `moon build` 生成 debug 二进制：`_build/native/debug/build/cmd/main/main.exe`。
- 每个用例运行 5 次，记录进程墙钟的中位数；统计数字在 5 次运行中完全一致（确定性）。
- 耗时包含进程启动与输入解析，小实例主要受启动开销影响，不应据此推断求解器吞吐。
- `propagations` 是传播轮次调用数，不是蕴含文字数。
- `learnt` 是累计学习子句数，`deleted` 是学习库累计删除数，存活学习子句为 `learnt - deleted`。

## 3. 结果

| 用例 | 命令参数 | 结果 | decisions | propagations | conflicts | restarts | learnt | deleted | 中位耗时 (ms) |
| --- | --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 8 皇后 | `queens 8` | SAT | 25 | 40 | 13 | 0 | 13 | 0 | 19.25 |
| 10 皇后 | `queens 10` | SAT | 48 | 78 | 28 | 0 | 28 | 0 | 20.73 |
| 12 皇后 | `queens 12` | SAT | 45 | 75 | 28 | 0 | 28 | 0 | 22.65 |
| 数独 `examples/solved.sudoku` | `sudoku examples/solved.sudoku` | SAT | 0 | 2 | 0 | 0 | 0 | 0 | 37.51 |
| 随机 3-SAT 100v/426c seed=12345 | `solve examples/bench/random_3sat_100_426_seed12345.cnf` | SAT | 325 | 535 | 208 | 2 | 208 | 0 | 28.68 |
| PHP(7,6) | `solve examples/bench/php_7_6.cnf` | UNSAT | 2572 | 4610 | 2037 | 11 | 2036 | 1355 | 110.91 |

完整命令（在仓库根目录）：

```bash
moon build
_build/native/debug/build/cmd/main/main.exe queens 8
_build/native/debug/build/cmd/main/main.exe queens 10
_build/native/debug/build/cmd/main/main.exe queens 12
_build/native/debug/build/cmd/main/main.exe sudoku examples/solved.sudoku
_build/native/debug/build/cmd/main/main.exe solve examples/bench/random_3sat_100_426_seed12345.cnf
_build/native/debug/build/cmd/main/main.exe solve examples/bench/php_7_6.cnf
```

CLI 退出码：SAT = 10，UNSAT = 20，Unknown = 1。

## 4. 版本内前后对比

以下均为同一环境、同一输入的实测记录，仅用于说明本版本改动的效果。

| 阶段 | 8 皇后统计 | 随机 3-SAT 100v/426c seed=12345 |
| --- | --- | --- |
| 0.1.3 HEAD 基线 | decisions=106 propagations=208 conflicts=100 restarts=1 learnt=100 | 冲突分析内部错误（“缺少蕴含原因”），无法给出结果 |
| 仅 VSIDS 堆化（边界修复前） | 与基线逐项相同 | 同上 |
| 0.2.0 最终 | decisions=25 propagations=40 conflicts=13 restarts=0 learnt=13 | decisions=325 propagations=535 conflicts=208 restarts=2，SAT |

说明：

- VSIDS 堆化保持“活动度大者优先、相等时编号小者优先”的原有总序，堆化当步未改变 8 皇后、数独、UNSAT 样例的模型与统计。
- 8 皇后从 106/100 降到 25/13 来自 `boundaries` 回溯截断修复，不是堆化带来的启发式变化；新模型由测试独立验证满足 8 皇后全部约束。
- 随机 3-SAT 在基线上会触发冲突分析内部错误；最终版本可稳定返回 SAT，模型由随机差分测试与子句校验覆盖。

## 5. 固定种子随机 3-SAT 生成方式

`examples/bench/random_3sat_100_426_seed12345.cnf` 由以下 Python 3 脚本生成（`random.Random(12345)`，与系统时间无关）：

```python
import random
rng = random.Random(12345)
n, m = 100, 426
lines = [f"p cnf {n} {m}"]
for _ in range(m):
    vs = rng.sample(range(1, n + 1), 3)
    lits = [v if rng.random() < 0.5 else -v for v in vs]
    lines.append(" ".join(map(str, lits)) + " 0")
with open("random_3sat_100_426_seed12345.cnf", "w", newline="\n") as f:
    f.write("\n".join(lines) + "\n")
```

子句与文字排列均确定；文件已随仓库提交，可直接复现统计。

## 6. PHP(7,6) 生成方式

鸽巢原理实例：7 只鸽子、6 个洞，UNSAT。变量 `x(p,h) = p*6 + h + 1`。

```python
def php(n):
    pigeons, holes = n + 1, n
    def var(p, h): return p * holes + h + 1
    clauses = []
    for p in range(pigeons):
        clauses.append([var(p, h) for h in range(holes)])
    for h in range(holes):
        for p in range(pigeons):
            for q in range(p + 1, pigeons):
                clauses.append([-var(p, h), -var(q, h)])
    return holes * pigeons, clauses

nv, cs = php(6)
with open("php_7_6.cnf", "w", newline="\n") as f:
    f.write(f"p cnf {nv} {len(cs)}\n")
    for c in cs:
        f.write(" ".join(map(str, c)) + " 0\n")
```

该实例用于触发学习库精简：`deleted=1355 > 0`，同时结果仍为 UNSAT，并由回归测试固定。

## 7. 工业规模本地基准

本节记录 `examples/bench/industrial/` 的本地工业规模实例集。与公开竞赛集不同，这些实例不依赖网络下载，全部由固定种子的本地生成器产生，可逐字节复现。

### 7.1 机器口径

| 项目 | 值 |
| --- | --- |
| 操作系统 | Windows 11 Home China 10.0.26100 |
| CPU | Intel(R) Core(TM) i7-14650HX |
| 内存 | 16 GB |
| MoonBit | `moon 0.1.20261126 (ccd306a 2026-11-26)` |
| 编译器 | `moonc v1.0.0-rc1+3c0520448 (2026-11-26)` |
| Python | 3.13.15（`python -I -B`，仅标准库） |
| 目标 / 构建 | `native` / `--release` |

### 7.2 命令

```powershell
moon build --target native --release
python -I -B scripts/gen_instances.py
python -I -B scripts/bench_matrix.py --runs 2
```

`bench_matrix.py` 对每个实例执行 `main.exe solve --json --quiet <file>`，每个实例运行 2 次。墙钟由 Python `time.perf_counter()` 包住子进程，包含进程启动、读取、DIMACS 解析、求解和 JSON 输出。`--runs N` 改变重复次数；`--timeout-ms` 转发给 CLI 的截止时间，超时实例记为 UNKNOWN，且其求解统计不参与确定性比对。

### 7.3 实例集来源与构成

全部实例由 `scripts/gen_instances.py` 本地生成，不来自 SAT Competition、SATLIB 或其他公开数据集，也不访问网络。生成器只使用 Python 标准库，随机源是脚本内固定的 SplitMix64，种子写死在源码中。每个 CNF 首行为 `c generated by scripts/gen_instances.py seed=...`，随后是规范的 `p cnf <vars> <clauses>` 头。

| 族 | 生成口径 | 数量 | 预期 |
| --- | --- | ---: | :---: |
| PHP | PHP(n+1,n)，n=5..8 | 4 | UNSAT |
| 随机 3-SAT | 变量 50/100/150，子句/变量比 4.2/4.3，种子 1..5 | 30 | UNKNOWN |
| Tseitin 异或图 | 随机连通 3-正则图，48 顶点，奇电荷和 | 4 | UNSAT |
| Tseitin 异或图 | 随机连通 3-正则图，48 顶点，偶电荷和 | 4 | SAT |
| 图着色 SAT | n=60，k=3，按植入 3-着色构图 | 4 | SAT |
| 图着色 UNSAT | n=60，k=3，含 K4 障碍 | 4 | UNSAT |
| 合计 | | 50 | SAT 8 / UNSAT 12 / UNKNOWN 30 |

随机 3-SAT 的期望结果在生成时无法廉价判定，manifest 记为 `unknown`，实际结果由本轮基准给出。Tseitin 与图着色的 SAT/UNSAT 由构造保证；PHP 由鸽巢原理保证 UNSAT。

### 7.4 确定性检查

1. 生成器不使用系统时钟、`os.urandom`、Python `random` 或文件系统枚举顺序。manifest 按实例名排序，文件以固定 LF 换行写出。脚本写完每个文件后重新读取并核对 SHA-256，随后按 manifest 再校验一次。
2. 连续执行两次 `python -I -B scripts/gen_instances.py`，本机得到相同的 `manifest_sha256=368eca47d898d150f30bb5e2ff387f81d45f3b07f4a642f13039e48b50cc9981` 与 `directory_sha256=8a4dddabd05eec4297c87cd1f641fc56d14222bd50b16bdbd68c103a52d57531`；`directory_sha256` 覆盖目录内所有文件的相对路径与内容哈希。
3. `scripts/bench_matrix.py` 要求 `--runs` 至少为 2，逐实例比较两次运行的 `result` 与完整统计元组 `(decisions, propagations, conflicts, restarts, learnt_clauses, deleted_clauses, peak_learnt_clauses)`。任一项不同即以非零状态退出。耗时取各次最小值，`peak_rss_kb` 取各次最大值。
4. 默认命令下 50/50 个实例通过确定性检查；本轮 `php_9_8` 在默认 100,000 冲突预算处返回 UNKNOWN，该统计本身仍可复现。手工加 `--budget 5000000` 复跑同一实例得到 UNSAT、412,914 冲突、约 25.8 s，确认预期 UNSAT 无误，只是超过默认预算。

### 7.5 本轮结果

以下表格由 `python -I -B scripts/bench_matrix.py --runs 2` 生成，直接粘贴自脚本 stdout。时间单位为毫秒，`peak_rss_kb` 为子进程峰值常驻内存。

<!-- BEGIN INDUSTRIAL BENCH TABLE -->
| 实例 | 变量 | 子句 | 预期 | 结果 | conflicts | decisions | time_ms | peak_rss_kb |
| --- | ---: | ---: | :---: | :---: | ---: | ---: | ---: | ---: |
| coloring_sat_n60_k3_s1 | 180 | 1992 | SAT | SAT | 0 | 2 | 15.08 | 8040 |
| coloring_sat_n60_k3_s2 | 180 | 2028 | SAT | SAT | 2 | 5 | 14.89 | 7984 |
| coloring_sat_n60_k3_s3 | 180 | 2142 | SAT | SAT | 0 | 4 | 15.14 | 7960 |
| coloring_sat_n60_k3_s4 | 180 | 1953 | SAT | SAT | 0 | 3 | 15.41 | 7968 |
| coloring_unsat_n60_k3_s101 | 180 | 2106 | UNSAT | UNSAT | 7 | 7 | 14.42 | 7916 |
| coloring_unsat_n60_k3_s102 | 180 | 2001 | UNSAT | UNSAT | 7 | 7 | 15.17 | 7920 |
| coloring_unsat_n60_k3_s103 | 180 | 1995 | UNSAT | UNSAT | 7 | 7 | 15.84 | 7916 |
| coloring_unsat_n60_k3_s104 | 180 | 2013 | UNSAT | UNSAT | 7 | 7 | 15.22 | 7940 |
| php_6_5 | 30 | 81 | UNSAT | UNSAT | 147 | 172 | 14.38 | 7856 |
| php_7_6 | 42 | 133 | UNSAT | UNSAT | 641 | 783 | 23.93 | 7836 |
| php_8_7 | 56 | 204 | UNSAT | UNSAT | 8497 | 10254 | 198.82 | 7948 |
| php_9_8 | 72 | 297 | UNSAT | UNKNOWN | 100001 | 129987 | 3906.10 | 8320 |
| random_3sat_n100_m420_s1 | 100 | 420 | UNKNOWN | UNSAT | 531 | 633 | 22.03 | 7868 |
| random_3sat_n100_m420_s2 | 100 | 420 | UNKNOWN | SAT | 710 | 864 | 25.98 | 7904 |
| random_3sat_n100_m420_s3 | 100 | 420 | UNKNOWN | SAT | 121 | 165 | 14.05 | 7864 |
| random_3sat_n100_m420_s4 | 100 | 420 | UNKNOWN | SAT | 78 | 115 | 14.62 | 7860 |
| random_3sat_n100_m420_s5 | 100 | 420 | UNKNOWN | SAT | 122 | 173 | 13.41 | 7868 |
| random_3sat_n100_m430_s1 | 100 | 430 | UNKNOWN | UNSAT | 504 | 619 | 18.10 | 7884 |
| random_3sat_n100_m430_s2 | 100 | 430 | UNKNOWN | SAT | 375 | 469 | 18.12 | 7896 |
| random_3sat_n100_m430_s3 | 100 | 430 | UNKNOWN | SAT | 406 | 527 | 21.62 | 7892 |
| random_3sat_n100_m430_s4 | 100 | 430 | UNKNOWN | SAT | 81 | 119 | 14.23 | 7868 |
| random_3sat_n100_m430_s5 | 100 | 430 | UNKNOWN | SAT | 222 | 287 | 16.32 | 7924 |
| random_3sat_n150_m630_s1 | 150 | 630 | UNKNOWN | SAT | 1304 | 1614 | 40.43 | 7916 |
| random_3sat_n150_m630_s2 | 150 | 630 | UNKNOWN | UNSAT | 2743 | 3291 | 73.10 | 7852 |
| random_3sat_n150_m630_s3 | 150 | 630 | UNKNOWN | UNSAT | 3179 | 3808 | 89.98 | 7944 |
| random_3sat_n150_m630_s4 | 150 | 630 | UNKNOWN | SAT | 1847 | 2302 | 52.25 | 7904 |
| random_3sat_n150_m630_s5 | 150 | 630 | UNKNOWN | SAT | 2164 | 2636 | 59.87 | 7876 |
| random_3sat_n150_m645_s1 | 150 | 645 | UNKNOWN | SAT | 2634 | 3165 | 72.16 | 7892 |
| random_3sat_n150_m645_s2 | 150 | 645 | UNKNOWN | UNSAT | 1741 | 2055 | 49.91 | 7848 |
| random_3sat_n150_m645_s3 | 150 | 645 | UNKNOWN | UNSAT | 2924 | 3506 | 79.81 | 7968 |
| random_3sat_n150_m645_s4 | 150 | 645 | UNKNOWN | UNSAT | 3042 | 3634 | 79.02 | 7968 |
| random_3sat_n150_m645_s5 | 150 | 645 | UNKNOWN | UNSAT | 2012 | 2445 | 56.83 | 7884 |
| random_3sat_n50_m210_s1 | 50 | 210 | UNKNOWN | UNSAT | 79 | 93 | 13.41 | 7852 |
| random_3sat_n50_m210_s2 | 50 | 210 | UNKNOWN | UNSAT | 52 | 58 | 13.19 | 7864 |
| random_3sat_n50_m210_s3 | 50 | 210 | UNKNOWN | UNSAT | 31 | 36 | 12.95 | 7860 |
| random_3sat_n50_m210_s4 | 50 | 210 | UNKNOWN | SAT | 43 | 58 | 13.11 | 7856 |
| random_3sat_n50_m210_s5 | 50 | 210 | UNKNOWN | UNSAT | 51 | 58 | 12.36 | 7848 |
| random_3sat_n50_m215_s1 | 50 | 215 | UNKNOWN | UNSAT | 65 | 77 | 13.34 | 7828 |
| random_3sat_n50_m215_s2 | 50 | 215 | UNKNOWN | UNSAT | 48 | 51 | 12.15 | 7844 |
| random_3sat_n50_m215_s3 | 50 | 215 | UNKNOWN | UNSAT | 30 | 35 | 12.83 | 7848 |
| random_3sat_n50_m215_s4 | 50 | 215 | UNKNOWN | SAT | 43 | 53 | 13.15 | 7872 |
| random_3sat_n50_m215_s5 | 50 | 215 | UNKNOWN | UNSAT | 46 | 54 | 12.56 | 7860 |
| tseitin_n48_s1 | 72 | 192 | UNSAT | UNSAT | 11536 | 16246 | 175.26 | 7880 |
| tseitin_n48_s101 | 72 | 192 | SAT | SAT | 0 | 25 | 13.08 | 7848 |
| tseitin_n48_s102 | 72 | 192 | SAT | SAT | 0 | 25 | 12.01 | 7844 |
| tseitin_n48_s103 | 72 | 192 | SAT | SAT | 0 | 25 | 12.50 | 7844 |
| tseitin_n48_s104 | 72 | 192 | SAT | SAT | 0 | 26 | 11.17 | 7848 |
| tseitin_n48_s2 | 72 | 192 | UNSAT | UNSAT | 8994 | 13232 | 126.23 | 7868 |
| tseitin_n48_s3 | 72 | 192 | UNSAT | UNSAT | 5739 | 9432 | 85.65 | 7872 |
| tseitin_n48_s4 | 72 | 192 | UNSAT | UNSAT | 12445 | 22320 | 220.01 | 7920 |
<!-- END INDUSTRIAL BENCH TABLE -->

汇总：SAT=22，UNSAT=27，UNKNOWN=1，总冲突=175,258（各实例一次运行之和）。`php_9_8` 的 UNKNOWN 是默认冲突预算截断，不是求解器给出的满足性结论。峰值 RSS 集中在 7.8–8.7 MB，主要仍是运行时基线；本表用于版本间回归，不外推到更大实例。

### 7.6 与 PySAT 内置求解器对照

同一台机器、同一批实例，`python -I -B scripts/bench_compare.py --manifest --pysat-path <site-packages>` 对照 PySAT 1.9.dev25 的 MiniSat22 / Glucose3 / CaDiCaL。口径差异必须注意：quiescent 列是原生 release CLI 的进程墙钟（含启动、解析、求解与 JSON 输出），PySAT 列是 Python 进程内的求解时间（含 CNF 解析与求解器构建），不含解释器启动。本表只用于同机相对比较，不构成绝对性能结论。

50 个实例的满足性结论全部与 MiniSat22 一致；`php_9_8` 在 quiescent 下因默认冲突预算截断为 UNKNOWN，不计为分歧（表中记 `budget`）。

<!-- BEGIN PYSAT COMPARE TABLE -->
| instance | quiescent result | quiescent ms | conflicts | minisat22 ms | glucose3 ms | cadical153 ms | agree |
| --- | :---: | ---: | ---: | ---: | ---: | ---: | :---: |
| coloring_sat_n60_k3_s1 | SAT | 19.40 | 0 | 0.48 | 0.48 | 1.07 | yes |
| coloring_sat_n60_k3_s2 | SAT | 15.78 | 2 | 0.49 | 0.47 | 1.03 | yes |
| coloring_sat_n60_k3_s3 | SAT | 15.37 | 0 | 0.50 | 0.50 | 1.10 | yes |
| coloring_sat_n60_k3_s4 | SAT | 16.13 | 0 | 0.46 | 0.49 | 1.05 | yes |
| coloring_unsat_n60_k3_s101 | UNSAT | 15.57 | 7 | 0.52 | 0.53 | 1.17 | yes |
| coloring_unsat_n60_k3_s102 | UNSAT | 15.10 | 7 | 0.48 | 0.50 | 1.13 | yes |
| coloring_unsat_n60_k3_s103 | UNSAT | 16.43 | 7 | 0.48 | 0.49 | 1.06 | yes |
| coloring_unsat_n60_k3_s104 | UNSAT | 15.65 | 7 | 0.48 | 0.51 | 1.07 | yes |
| php_6_5 | UNSAT | 14.16 | 147 | 0.28 | 0.33 | 0.80 | yes |
| php_7_6 | UNSAT | 25.35 | 641 | 2.03 | 3.09 | 3.63 | yes |
| php_8_7 | UNSAT | 200.35 | 8497 | 22.01 | 53.26 | 28.77 | yes |
| php_9_8 | UNKNOWN | 3853.39 | 100001 | 186.28 | 691.22 | 220.75 | budget |
| random_3sat_n100_m420_s1 | UNSAT | 24.07 | 531 | 1.76 | 1.72 | 3.41 | yes |
| random_3sat_n100_m420_s2 | SAT | 27.72 | 710 | 0.33 | 0.31 | 2.01 | yes |
| random_3sat_n100_m420_s3 | SAT | 15.89 | 121 | 0.74 | 0.83 | 3.15 | yes |
| random_3sat_n100_m420_s4 | SAT | 15.41 | 78 | 0.66 | 0.60 | 0.80 | yes |
| random_3sat_n100_m420_s5 | SAT | 15.54 | 122 | 0.35 | 0.47 | 2.80 | yes |
| random_3sat_n100_m430_s1 | UNSAT | 21.69 | 504 | 1.34 | 1.47 | 3.29 | yes |
| random_3sat_n100_m430_s2 | SAT | 21.61 | 375 | 1.72 | 2.23 | 2.68 | yes |
| random_3sat_n100_m430_s3 | SAT | 20.30 | 406 | 1.62 | 1.74 | 3.44 | yes |
| random_3sat_n100_m430_s4 | SAT | 14.59 | 81 | 1.08 | 0.49 | 1.74 | yes |
| random_3sat_n100_m430_s5 | SAT | 15.84 | 222 | 1.21 | 1.09 | 2.85 | yes |
| random_3sat_n150_m630_s1 | SAT | 43.62 | 1304 | 0.41 | 0.39 | 19.00 | yes |
| random_3sat_n150_m630_s2 | UNSAT | 71.99 | 2743 | 10.06 | 18.54 | 38.84 | yes |
| random_3sat_n150_m630_s3 | UNSAT | 94.81 | 3179 | 12.11 | 41.43 | 45.59 | yes |
| random_3sat_n150_m630_s4 | SAT | 53.28 | 1847 | 3.87 | 12.86 | 21.99 | yes |
| random_3sat_n150_m630_s5 | SAT | 61.84 | 2164 | 4.15 | 5.46 | 23.75 | yes |
| random_3sat_n150_m645_s1 | SAT | 80.61 | 2634 | 2.74 | 17.44 | 4.96 | yes |
| random_3sat_n150_m645_s2 | UNSAT | 51.80 | 1741 | 7.19 | 14.23 | 17.10 | yes |
| random_3sat_n150_m645_s3 | UNSAT | 81.25 | 2924 | 9.83 | 30.18 | 31.41 | yes |
| random_3sat_n150_m645_s4 | UNSAT | 84.13 | 3042 | 9.26 | 19.17 | 29.74 | yes |
| random_3sat_n150_m645_s5 | UNSAT | 56.90 | 2012 | 7.10 | 10.94 | 28.00 | yes |
| random_3sat_n50_m210_s1 | UNSAT | 15.07 | 79 | 0.28 | 0.31 | 0.82 | yes |
| random_3sat_n50_m210_s2 | UNSAT | 14.08 | 52 | 0.23 | 0.25 | 0.77 | yes |
| random_3sat_n50_m210_s3 | UNSAT | 13.85 | 31 | 0.18 | 0.17 | 0.68 | yes |
| random_3sat_n50_m210_s4 | SAT | 14.09 | 43 | 0.14 | 0.13 | 0.59 | yes |
| random_3sat_n50_m210_s5 | UNSAT | 12.91 | 51 | 0.20 | 0.19 | 0.73 | yes |
| random_3sat_n50_m215_s1 | UNSAT | 13.31 | 65 | 0.24 | 0.23 | 0.72 | yes |
| random_3sat_n50_m215_s2 | UNSAT | 13.10 | 48 | 0.26 | 0.24 | 0.78 | yes |
| random_3sat_n50_m215_s3 | UNSAT | 13.97 | 30 | 0.18 | 0.16 | 0.85 | yes |
| random_3sat_n50_m215_s4 | SAT | 14.62 | 43 | 0.20 | 0.20 | 0.80 | yes |
| random_3sat_n50_m215_s5 | UNSAT | 13.70 | 46 | 0.18 | 0.20 | 0.71 | yes |
| tseitin_n48_s1 | UNSAT | 179.50 | 11536 | 59.91 | 54.53 | 63.51 | yes |
| tseitin_n48_s101 | SAT | 14.78 | 0 | 0.12 | 0.12 | 0.61 | yes |
| tseitin_n48_s102 | SAT | 14.59 | 0 | 0.11 | 0.10 | 0.56 | yes |
| tseitin_n48_s103 | SAT | 13.70 | 0 | 0.13 | 0.15 | 0.64 | yes |
| tseitin_n48_s104 | SAT | 13.97 | 0 | 0.13 | 0.11 | 0.59 | yes |
| tseitin_n48_s2 | UNSAT | 129.85 | 8994 | 88.21 | 12.66 | 147.30 | yes |
| tseitin_n48_s3 | UNSAT | 88.99 | 5739 | 67.02 | 41.56 | 60.22 | yes |
| tseitin_n48_s4 | UNSAT | 226.06 | 12445 | 52.72 | 21.37 | 40.66 | yes |

<!-- END PYSAT COMPARE TABLE -->

## 8. 公开 DIMACS 基准（SATLIB）

固定 50 个 SATLIB/DIMACS 实例（DUBOIS、JNH、PARITY、SSA、BF、AIM、II 七个家族），由 `scripts/fetch_public.py` 下载到仓库外缓存并记录 SHA-256，`scripts/bench_public.py` 做同机 MiniSat22 对照。

本机结果（冲突预算 100000、墙钟上限 60 秒、重复 3 次，release CLI）：

| 求解器 | SAT | UNSAT | UNKNOWN | 总冲突 | PAR-2 总和 |
| --- | --- | --- | --- | --- | --- |
| quiescent | 19 | 31 | 0 | 46,819 | 3.15 s |
| MiniSat22 | 19 | 31 | 0 | 27,844 | 0.24 s |

50 个已判定实例的结论与 MiniSat22 全部一致；quiescent 的搜索统计在 150 次运行中逐次一致。完整单实例表、复现命令与计时口径见 [PUBLIC-BENCHMARKS.md](PUBLIC-BENCHMARKS.md)。

SAT Competition 2005–2011 工业/应用赛道的 52 个实例由 `scripts/fetch_industrial.py` 按 benchmark-database.de 的实例 id 与 SHA-256 固定。本机结果（预算 100000、墙钟上限 5 秒、重复 3 次）：

| 求解器 | SAT | UNSAT | UNKNOWN | 超时/错误 | 总冲突 | PAR-2 总和 |
| --- | --- | --- | --- | --- | --- | --- |
| quiescent | 17 | 1 | 33 | 1 | 486,686 | 346.40 s |
| MiniSat22 | 19 | 2 | 0 | 31 | 62,715 | 314.20 s |

两边都判定的 18 个实例结论一致；quiescent 在已判定实例的 54 次运行中统计一致。完整单实例表与复现说明见 [PUBLIC-BENCHMARKS-INDUSTRIAL.md](PUBLIC-BENCHMARKS-INDUSTRIAL.md)。本次复现时 benchmark-database.de 不可达，使用按同一清单校验过 SHA-256 的缓存。

### 8.1 基准 runner 的调用方式

`scripts/bench_public.py` 支持可重复 `--instance` 与 `--timeout`，以及 `--track`、`--year`、`--limit`、`--self-test`；`--cli` 省略时按 `scripts/bench_solver.py` 的规则自动定位 native release CLI。JSON 报告新增 `schema_version`、`machine`、`toolchain`、`config`、每个 timeout 档的 `results[]` 与按档/按赛道的 `summary`；Markdown 按 track 分组，UNKNOWN 与超时行保留不剔除。manifest 缺少 `track` 时回退到 `kind`（再回退 `family`），缺少 `year` 时记为 `unknown`。

本节只说明方法，第 7、8 节的历史结果未重跑、未改写。

```powershell
# 仓库内自检：formula.cnf(UNSAT) 与 formula_sat.cnf(SAT)
python -I -B scripts/bench_public.py --self-test --budget 1000 --timeout 5

# 小样本显式实例
python -I -B scripts/bench_public.py --instance examples/formula.cnf `
  --instance examples/formula_sat.cnf --budget 1000 --timeout 5 `
  --json _build/bench-smoke.json --markdown _build/bench-smoke.md

# 分赛道过滤与多 timeout 档
python -I -B scripts/bench_public.py --manifest examples/bench/industrial/manifest.json `
  --track coloring --year unknown --limit 2 --budget 100000 `
  --timeout 5 --timeout 60 --json _build/industrial-limit2.json
```

PAR-2 聚合口径：单实例某 timeout 档的 `repetitions` 次运行全部判定时，取各次墙钟中位数；任一重复未判定（UNKNOWN、超时或错误）时取 `2 × timeout`。`summary` 汇总各实例 PAR-2，顶层取最大 timeout 档，各档明细在 `summary.by_timeout`；`runs`/`deterministic` 的分子分母是“已判定实例数 × repetitions”。

增量求解的独立对照见 [INCREMENTAL-BENCHMARK.md](INCREMENTAL-BENCHMARK.md)。

## 9. EMA 活动度固定小集 A/B

本节只比较默认 VSIDS（`ema_alpha=0.0`）与可选确定性 EMA（`--ema`，默认 alpha `0.1`；另列 `--ema-alpha 0.5`）。所有实例使用同一冲突预算 `--budget 100000`、同一墙钟上限 `--timeout-ms 60000`，没有为 EMA 放宽预算、删除实例或更换输入。构建为 `moon build --target native --release`，同一台机器（第 1 节）与 MoonBit 工具链 `0.1.20261126`。每个组合 1 次预热 + 5 次测量，表中墙钟为后 5 次进程墙钟中位数，含约 10–20 ms 进程启动；冲突数在 5 次运行中完全一致。

`bf0432-007.cnf` 的建议路径为 `examples/bench/industrial/bf/bf0432-007.cnf`，该文件未随本地工业集提交；本节使用公开实例缓存 `_build/public/bf/bf0432-007.cnf`（由 `scripts/fetch_public.py` 获取，未提交、未修改）。

| 实例 | 模式 | 结论 | 退出码 | conflicts | 墙钟中位 (ms) |
| --- | --- | --- | ---: | ---: | ---: |
| `examples/bench/php_7_6.cnf` | 默认 | UNSAT | 20 | 641 | 25.3 |
| `examples/bench/php_7_6.cnf` | `--ema` (0.1) | UNSAT | 20 | 621 | 21.3 |
| `examples/bench/php_7_6.cnf` | `--ema --ema-alpha 0.5` | UNSAT | 20 | 450 | 20.9 |
| `examples/bench/industrial/php/php_8_7.cnf` | 默认 | UNSAT | 20 | 8497 | 212.1 |
| `examples/bench/industrial/php/php_8_7.cnf` | `--ema` (0.1) | UNSAT | 20 | 1557 | 44.3 |
| `examples/bench/industrial/php/php_8_7.cnf` | `--ema --ema-alpha 0.5` | UNSAT | 20 | 774 | 35.4 |
| `examples/bench/industrial/coloring/coloring_sat_n60_k3_s1.cnf` | 默认 | SAT | 10 | 0 | 13.5 |
| `examples/bench/industrial/coloring/coloring_sat_n60_k3_s1.cnf` | `--ema` (0.1) | SAT | 10 | 0 | 13.7 |
| `examples/bench/industrial/coloring/coloring_sat_n60_k3_s1.cnf` | `--ema --ema-alpha 0.5` | SAT | 10 | 0 | 13.4 |
| `_build/public/bf/bf0432-007.cnf` | 默认 | UNSAT | 20 | 455 | 39.6 |
| `_build/public/bf/bf0432-007.cnf` | `--ema` (0.1) | UNSAT | 20 | 488 | 43.5 |
| `_build/public/bf/bf0432-007.cnf` | `--ema --ema-alpha 0.5` | UNSAT | 20 | 486 | 42.1 |

结论（保守）：

- 三个 UNSAT 实例结论一致，SAT 实例模型在两种模式下均通过内部 `validate_model`。
- EMA 在 PHP 两个实例上减少冲突与墙钟（PHP(8,7) 从 8497 降到 1557/774），但 `bf0432-007` 上冲突从 455 升到 488/486、墙钟略增，着色的 0 冲突实例只剩进程启动噪声。
- 因此本小集不支持“EMA 普遍提升性能”的结论；它只证明 EMA 可用、默认关闭时行为不变，并在部分 PHP 实例上观察到收益。收益不能外推到其他实例族或工业全集。
- 原始记录见 `_build/graph-evidence/PERF-03/ab_results.json` 与 `_build/graph-evidence/PERF-03/ab_run.log`。

## 10. 限制

- 第 7 节的 50 个本地实例最大 300 变量；第 8 节的 50 个公开实例最大 19,368 条子句；第 9 节的 EMA A/B 只有 4 个实例，其中 1 个在根层即 SAT，不能代表工业全集。两者都不是 SAT Competition 工业赛道全集，峰值内存主要来自运行时基线，不能外推到更大实例。
- 已与 PySAT 内置的 MiniSat22 / Glucose3 / CaDiCaL 做同机对照（见 7.6），但计时口径不同，不能直接换算为内核速度比；未与 Kissat 等原生二进制求解器对照。
- debug 构建的绝对耗时不代表发布性能；版本间比较仅在相同构建模式下有效。
- 跨平台浮点活动度可能有极小差异，统计与模型不承诺跨平台逐位一致。

## 11. 性能门禁基线（PERF-04）

### 11.1 基线口径

| 项目 | 值 |
| --- | --- |
| 求解器源码 | `47ace37`（`feat(solver): add optional deterministic EMA activity`）；测量期间并行落地的 `cad907f` 只改 README/集成文档/quickstart 脚本，不改变构建输入 |
| 操作系统 | Windows 11 Home China 10.0.26100 |
| CPU / 内存 | Intel(R) Core(TM) i7-14650HX / 16 GB |
| MoonBit | `moon 0.1.20261126 (ccd306a 2026-11-26)` |
| 编译器 | `moonc v1.0.0-rc1+3c0520448 (2026-11-26)` |
| Python | 3.13.15（`python -I -B`） |
| 构建 / 目标 | `moon build --target native --release` / native |
| 冲突预算 | 100000 |
| 墙钟上限 | 5 秒（CLI `--timeout-ms 5000`） |
| 重复次数 | 1 |
| 基线文件 | [`docs/bench-baseline.json`](bench-baseline.json)，schema 1，共 102 条逐实例记录 |

基线由当前 release CLI 直接测得，不是历史数字的复制：

- 本地 50 实例（`examples/bench/industrial/manifest.json`）：SAT 22 / UNSAT 27 / UNKNOWN 1，总冲突 175,258。UNKNOWN 为 `php_9_8` 在默认预算处的截断。
- 公开 52 实例（SAT Competition industrial/application 2005–2011）：缓存位于 `_build/sc/`，52 个文件全部通过 `scripts/sat_competition_manifest.json` 的 SHA-256 校验。结果 SAT 17 / UNSAT 1 / UNKNOWN 33 / timeout 1，总冲突 391,107。该总冲突与第 8 节历史记录的 486,686 不同，原因是求解器版本已变化；本节不改写历史表。

### 11.2 门禁用法

`scripts/bench_gate.py` 按实例比较基线与候选的结论和冲突数，支持 `--baseline`、`--candidate`、`--manifest`、`--instance`、`--budget`、`--timeout`、`--tolerance`、`--cli`、`--json`。`--tolerance` 必须为有限非负数；NaN/Inf 被拒绝并以退出码 2 终止，避免用非有限值关闭冲突回归判定。候选可以来自 `--candidate` 报告（兼容 `bench_public.py` 的 `results[]` schema），也可以省略 `--candidate` 由门禁现场运行 manifest。

```powershell
moon build --target native --release

# 验收命令：现场跑本地 50，预算/超时取自基线
python -I -B scripts/bench_gate.py `
  --baseline docs/bench-baseline.json `
  --manifest examples/bench/industrial/manifest.json `
  --tolerance 0.05

# 对已有候选报告做比较；--instance 可重复；--cli 可显式指定二进制
python -I -B scripts/bench_gate.py --baseline docs/bench-baseline.json `
  --candidate _build/candidate.json --tolerance 0.05 --json _build/gate.json
python -I -B scripts/bench_gate.py --baseline docs/bench-baseline.json `
  --instance examples/bench/industrial/php/php_8_7.cnf `
  --budget 100000 --timeout 5 --tolerance 0.05 `
  --cli _build/native/release/build/cmd/main/main.exe
```

判定规则：

- 结论变化（SAT/UNSAT 互换）为回归；已解算实例变成 UNKNOWN/timeout/error 为回归；基线与候选都未判定（UNKNOWN/timeout）时如实报告，不按冲突数惩罚。
- 基线 UNKNOWN/timeout、候选 SAT/UNSAT 判为改善。
- 双方都已解算时，`(候选冲突 - 基线冲突) / 基线冲突 > --tolerance` 为回归；基线冲突为 0 时，候选冲突非零即回归。
- 任一回归、候选缺实例、基线缺实例或候选错误时退出 1；无回归退出 0；参数/输入错误退出 2。
- `--json` 报告包含逐实例基线/候选状态、冲突、墙钟、冲突比例、汇总与退出码。

2026-12-02 的验收运行结果：

| 检查 | 命令/输入 | 结果 |
| --- | --- | --- |
| 本地 50 现场门禁 | 验收命令（`--tolerance 0.05`） | `GATE PASS instances=50 unchanged=50 ...`，退出 0 |
| 公开 52 自洽门禁 | `--candidate public52-baseline-run.json --manifest public52-manifest.json` | `GATE PASS instances=52 unchanged=52 ...`，退出 0 |
| 负向：基线已解冲突减半 | `php_7_6` 641 → 320，候选 641 | 退出 1，报告 100.3% 冲突回归 |
| 负向：基线已解改 UNKNOWN | `tseitin_n48_s1` 基线改为 UNKNOWN，候选 UNSAT | 退出 0，报告 `IMPROVED`（按“基线未知、候选已解算为改善”） |
| 负向：候选已解改 UNKNOWN | `php_7_6` 候选改为 UNKNOWN | 退出 1，报告 `baseline unsat became unknown` |
| 选项冒烟 | `--instance` + `--budget` + `--timeout` + `--cli` + `--json` | 退出 0，`unchanged=1` |

### 11.3 10 实例参数扫描

固定子集（SAT/UNSAT 混合，均使用预算 100000、超时 5 秒、每次运行 1 次）：`random_3sat_n50_m210_s4`、`random_3sat_n100_m420_s2`、`random_3sat_n150_m630_s1`、`random_3sat_n150_m645_s1`（SAT）；`php_7_6`、`php_8_7`、`random_3sat_n100_m420_s1`、`random_3sat_n150_m645_s3`、`tseitin_n48_s1`、`tseitin_n48_s2`（UNSAT）。restart/LBD 改动需重新构建；`max_learnts` 与 EMA 通过 CLI 传入，无需重建。

| 配置 | restart 间隔 | LBD 窗口 | max_learnts | EMA alpha | 10 实例总冲突 | 相对默认 | 结论变化 / 主要 >5% 回归 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | --- |
| 默认 | 100 | 50 | 20000 | 0（关闭） | 37,814 | — | — |
| max_learnts | 100 | 50 | 10000 | 0 | 37,814 | 0.0% | 无变化 |
| max_learnts | 100 | 50 | 20000 | 0 | 37,814 | 0.0% | 无变化（与默认逐实例冲突相同） |
| EMA 0.1 | 100 | 50 | 20000 | 0.1 | 241,575 | +538.9% | `tseitin_n48_s1/s2` UNSAT→UNKNOWN；`random_3sat_n150_m645_s3` 2,924→42,036 |
| EMA 0.5 | 100 | 50 | 20000 | 0.5 | 383,996 | +915.5% | `random_3sat_n150_m645_s3`、`tseitin_n48_s1/s2` UNSAT→UNKNOWN；`random_3sat_n150_m630_s1` 1,304→52,578 |
| restart 50 | 50 | 50 | 20000 | 0 | 42,273 | +11.8% | `php_8_7` 8,497→20,347（+139.5%）；`php_7_6` +19.3%；`random_3sat_n150_m645_s3` +21.5% |
| restart 200 | 200 | 50 | 20000 | 0 | 32,140 | −15.0% | `php_7_6` +6.2%；`random_3sat_n100_m420_s1` +10.7%；`tseitin_n48_s1` 11,536→14,678（+27.2%） |
| LBD 25 | 100 | 25 | 20000 | 0 | 38,683 | +2.3% | `php_7_6` +14.0%；`php_8_7` +9.2% |
| LBD 100 | 100 | 100 | 20000 | 0 | 147,219 | +289.3% | `php_8_7` UNSAT→UNKNOWN；`tseitin_n48_s2` 8,994→25,952（+188.5%） |
| restart 200 + LBD 25 | 200 | 25 | 20000 | 0 | 35,600 | −5.9% | `php_7_6` +29.5%；`random_3sat_n100_m420_s1` +10.7%；`tseitin_n48_s1` +27.2% |
| restart 200 + LBD 100 | 200 | 100 | 20000 | 0 | 146,492 | +287.4% | `php_8_7` UNSAT→UNKNOWN；`tseitin_n48_s2` +188.5% |

`max_learnts=10000` 与 `20000` 在这 10 个实例上逐实例冲突完全相同，说明该子集没有触及能改变搜索的精简阈值；没有理由据此调整默认 `20000`。EMA 0.1 在 PHP 与部分随机 3-SAT 上明显减少冲突，但在 Tseitin 上把 UNSAT 推成 UNKNOWN，不能作为默认。restart 200 是子集上总冲突最低的配置（−15.0%），因此被选为唯一进入完整 50 实例门禁的候选；LBD 25/100、restart 50 与两种组合均在子集上出现更大的单实例回归或结论变化。

### 11.4 完整本地 50 实例门禁与选择

对 restart=200 / LBD=50 的候选运行完整本地 50 实例门禁（预算 100000、超时 5 秒、容差 5%）：

```text
REGRESS php_7_6: 641 -> 681 (6.2%)
REGRESS random_3sat_n100_m420_s1: 531 -> 588 (10.7%)
REGRESS random_3sat_n100_m420_s5: 122 -> 518 (324.6%)
REGRESS random_3sat_n100_m430_s1: 504 -> 537 (6.5%)
REGRESS random_3sat_n100_m430_s2: 375 -> 720 (92.0%)
REGRESS random_3sat_n100_m430_s3: 406 -> 578 (42.4%)
REGRESS random_3sat_n100_m430_s5: 222 -> 312 (40.5%)
REGRESS random_3sat_n150_m630_s2: 2743 -> 3707 (35.1%)
REGRESS random_3sat_n150_m630_s3: 3179 -> 3709 (16.7%)
REGRESS random_3sat_n150_m645_s5: 2012 -> 2511 (24.8%)
REGRESS tseitin_n48_s1: 11536 -> 14678 (27.2%)
GATE FAIL instances=50 unchanged=39 improved=0 regressed=11 ...
```

没有结论回归，但 11/50 个实例的冲突回归超过 5%，不满足“无结论回归且冲突回归 ≤5%”。其余配置在 10 实例子集上已经出现更大的回归或结论变化，因此：

**无稳健收益，不更改默认。**

默认配置固定为 restart 间隔 100、LBD 窗口 50、`max_learnts=20000`、EMA alpha=0（EMA 仍由 CLI `--ema` 显式开启）。`src/solver.mbt` 未做修改，公开 API 与版本号不变。

### 11.5 证据与复现

- 基线：[`docs/bench-baseline.json`](bench-baseline.json)
- 门禁脚本：[`scripts/bench_gate.py`](../scripts/bench_gate.py)
- 本地 50 基线原始报告：`_build/graph-evidence/PERF-04/local-baseline-run.json`
- 公开 52 基线原始报告：`_build/graph-evidence/PERF-04/public52-baseline-run.json`
- 参数扫描原始记录：`_build/graph-evidence/PERF-04/scan-cli.jsonl`、`_build/graph-evidence/PERF-04/scan-restart-lbd.jsonl`
- restart=200 完整集门禁：`_build/graph-evidence/PERF-04/gate-r200-local50.log`、`gate-r200-local50.json`
- 验收/负向/公开自洽日志：`_build/graph-evidence/PERF-04/gate-acceptance-final.log`、`gate-negative-halved.log`、`gate-negative-unknown.log`、`gate-solved-to-unknown.log`、`gate-public52-selfcheck.log`、`gate-options-smoke.json`

复现本地基线：

```powershell
moon build --target native --release
python -I -B scripts/bench_public.py `
  --manifest examples/bench/industrial/manifest.json `
  --budget 100000 --timeout 5 --repetitions 1 --skip-minisat `
  --json _build/graph-evidence/PERF-04/local-baseline-run.json
```

复现公开 52（缓存 `_build/sc` 可用时）：按 `scripts/sat_competition_manifest.json` 中 `year <= 2011` 的 52 条记录生成绝对路径 manifest，再以同一 `bench_public.py` 参数运行。本轮 52 个文件全部存在且 SHA-256 校验通过，没有用缺失缓存或伪造记录填充。

## 12. PERF-07 大实例吞吐剖面与 no-change 结论

执行基线 HEAD `be735b5`（工作树仅新增 `graph/` 未跟踪目录，源码未改）。本节记录固定 10 实例（`examples/bench/industrial/manifest.json` 前 10 条）的剖面、候选优化实验，以及按契约第 4 条回退代码的依据。**最终 `src/solver.mbt`、`src/dimacs.mbt` 均未修改，公开 API、结论、模型、确定性与证书语义不变，版本仍为 0.9.0-rc1。**

### 12.1 固定 10 实例剖面（budget=100000，timeout=5，repetitions=3×3 批，墙钟为批次中位数）

| 实例 | 结论 | 冲突 | 传播 | 决策 | 墙钟 ms |
| --- | --- | ---: | ---: | ---: | ---: |
| coloring_sat_n60_k3_s1 | sat | 0 | 4 | 2 | 14.78 |
| coloring_sat_n60_k3_s2 | sat | 2 | 9 | 5 | 14.79 |
| coloring_sat_n60_k3_s3 | sat | 0 | 6 | 4 | 14.85 |
| coloring_sat_n60_k3_s4 | sat | 0 | 5 | 3 | 14.43 |
| coloring_unsat_n60_k3_s101 | unsat | 7 | 15 | 7 | 14.57 |
| coloring_unsat_n60_k3_s102 | unsat | 7 | 15 | 7 | 13.54 |
| coloring_unsat_n60_k3_s103 | unsat | 7 | 15 | 7 | 14.29 |
| coloring_unsat_n60_k3_s104 | unsat | 7 | 15 | 7 | 13.49 |
| php_6_5 | unsat | 147 | 320 | 172 | 12.97 |
| php_7_6 | unsat | 641 | 1425 | 783 | 23.97 |

三批统计完全一致：`conflicts=818`、`deterministic=30/30`、无 timeout/error。原始报告为 `_build/graph-evidence/PERF-07/profile-before-{1,2,3}.json`。

阶段拆解（仓库外临时副本插桩 `@bench.monotonic_clock_start/end`，非工作树代码；5–7 次中位数，单位 µs）：

| 实例 | 规范化 | 预处理 | 建 watch | 搜索 | 其中传播 |
| --- | ---: | ---: | ---: | ---: | ---: |
| coloring_sat_n60_k3_s1 | 580 | 17 | 239 | 249 | 97 |
| coloring_unsat_n60_k3_s101 | 651 | 18 | 239 | 205 | 53 |
| php_6_5 | 30 | 4 | 18 | 1053 | 714 |
| php_7_6 | 57 | 4 | 24 | 11467 | 9806 |
| php_8_7（诊断，非门禁集） | 71 | 5 | 36 | 183882 | 163759 |

关键事实：

- 空/单子句 CNF 的进程墙钟下限为 11.4–11.9 ms；10 实例中 9 个的规范化+搜索合计仅约 0.8–1.1 ms，**墙钟由约 11.5 ms 的进程启动主导**（预算 0 与完整求解墙钟几乎相同）。
- DIMACS 解析约 1.1 ms/22 KB（coloring）；规范化约 0.6 ms，约占墙钟 4%；解析+规范化合计约 11%（相对约 14.8 ms）。
- `php_7_6` 是唯一搜索可观（约 11.5 ms）的实例，其中 `propagate` 占搜索 86%（9806/11467 µs）；`php_8_7` 同构，传播占 89%。
- `propagate`/`add_watch` 的 watch 表类型在 `src/solver_wbtest.mbt` 中有 3 处直接以 `@hashmap.HashMap[Int32, Array[Int32]]` 构造并传参，且该测试文件含 10 个用例；改为数组索引会破坏这些测试契约，因此不做无数据支撑的 watch 存储重构。

### 12.2 候选优化实验（已回退）

唯一数据支撑的局部候选：`normalize_clauses` 对长度 ≤16 的子句用 O(k²) 线性扫描判重/重言，替代每个子句分配一个 `HashMap`；输出与哈希路径逐字一致。在仓库外临时副本验证后，因固定 10 实例无可复现墙钟改善而回退。

实测（`bench_public.py --cli`，同一 manifest/budget/timeout，repetitions=3，基线与候选交错 3 批）：

| 批次 | 基线 10 实例中位数之和 ms | 候选 ms | 差 |
| --- | ---: | ---: | ---: |
| 1 | 150.38 | 150.65 | +0.18% |
| 2 | 146.85 | 151.18 | +2.95% |
| 3 | 152.95 | 149.79 | -2.07% |
| 中位数 | 150.38 | 150.65 | **+0.27 ms（+0.18%）** |

候选仅在 1/3 批更快，方向和幅度均落在批次级系统噪声内；所有批次的 `status`/`conflicts` 与基线完全一致（`conflicts=818`）。另做 6 批逐次交错对照，候选 5/6 批更快、中位数 -1.18%，但该幅度同样无法由顺序正式批次复现。`normalize-ab.*`/`normalize-abc.*` 是仓库外候选二进制与基线/对照二进制的逐次交错批次，仅用于判断候选是否值得保留；契约要求的正式 before/after 批次未复现收益，因此按正式协议判为 no-change。

合成大 CNF（budget=0，隔离解析+规范化+建 watch）上候选确实更快：5 万子句 139.0→126.9 ms（-8.7%），20 万子句 444.9→396.2 ms（-11%）。但这只说明规范化阶段可加速，**在契约固定的 10 实例上规范化仅约 0.6 ms/实例（约占墙钟 4%），收益被约 11.5 ms 启动开销与噪声淹没，达不到“可复现墙钟改善”**。

### 12.3 结论与证据

按契约第 4 条：固定 10 实例未出现可复现墙钟改善，且不存在冲突/结论回归，因此**回退全部代码改动，保留 no-change 结论**；不发布新版、不改 API/版本、未触碰 `docs/api-baseline.txt`。最终验收命令在回退后的工作树退出 0（151/151 测试，`GATE PASS instances=10 unchanged=10 ... regressed=0`）。

- 剖面原始报告：`_build/graph-evidence/PERF-07/profile-before-{1,2,3}.json`、`profile-after-{1,2,3}.json`
- 阶段拆解：`_build/graph-evidence/PERF-07/phase-decompose.txt`、`core-profile.txt`、`internal-profile.txt`
- 候选 A/B：`_build/graph-evidence/PERF-07/official-before-after.txt`、`paired-batches.txt`、`normalize-ab.txt`、`normalize-abc.txt`、`normalize-large.txt`
- 门禁与测试：`_build/graph-evidence/PERF-07/bench-gate-after.txt`、`acceptance-after-revert.txt`、`moon-test-after.txt`

复现剖面：

```powershell
moon build --target native --release
python -I -B scripts/bench_public.py `
  --manifest examples/bench/industrial/manifest.json --limit 10 `
  --budget 100000 --timeout 5 --repetitions 3 --skip-minisat `
  --json _build/graph-evidence/PERF-07/profile-before-1.json
python -I -B scripts/bench_gate.py --baseline docs/bench-baseline.json `
  --manifest examples/bench/industrial/manifest.json --tolerance 0.05 --limit 10
```

## 13. PERF-09 单参数收敛筛选（no-change）

日期：2026-12-04。目标：同一 `budget=100000`、`timeout=5s`、`repetitions=1`、`--skip-minisat` 配置下，在 119 固定实例上把 solved 从 22 提到至少 23，且已解实例不退化、PAR-2 上涨不超过 2%。机器与工具链同第 12 节（Windows 11 AMD64，moonc `1.0.0-rc1+3c0520448`）。

筛选集为 20 个按赛道分层的 UNKNOWN 实例（`_build/graph-evidence/PERF-09/subset.json`），基线 20/20 仍 UNKNOWN、PAR-2 200.0s。逐个单变量构建 release CLI，测量完后回退：

| 变体 | 改动 | 20 例冲突下降/上升 | solved 变化 | 结论 |
| --- | --- | ---: | ---: | --- |
| A | LBD 重启阈值 1.43×→1.25× | 0 / 16 | 0 | 变差 |
| B | 重启时删除 LBD>2 | 0 / 16 | 0 | 明显变差，部分打满 100k |
| D | 重启时删除 LBD>6 | 14 / 4 | 0 | 冲突下降，但需全量确认 |
| E | Luby 重启基数 100→50 | 3 / 12 | 0 | 变差 |
| F | LBD 重启阈值 1.43×→1.6× | 3 / 12 | 0 | 变差 |
| G | VSIDS 衰减 0.95→0.99 | 4 / 12 | 0 | 变差 |

D 进入全量 119：仍为 19 SAT / 3 UNSAT / 96 UNKNOWN / 1 watchdog，solved 22/119；PAR-2 979.32s 对基线 980.13s（−0.08%，墙钟噪声内），无新增判定、无已解退化。未达到 solved≥23 的目标。

结论：本轮单参数调整没有带来 solved 增益。D 的“冲突更少”主要来自更大的学习库拖慢传播，在 5s 墙钟下未转化为判定；其余方向直接变差。全部代码改动已回退，`src/solver.mbt` 与提交 `1571822` 一致，不改变默认行为。

复现：

```bash
python -I -B scripts/bench_public.py --manifest _build/graph-evidence/PERF-09/subset.json   --cli _build/native/release/build/cmd/main/main.exe --budget 100000 --timeout 5   --repetitions 1 --skip-minisat   --json _build/graph-evidence/PERF-09/subset-baseline.json
python -I -B scripts/bench_public.py --manifest _build/graph-evidence/PERF-09/full.json   --cli _build/native/release/build/cmd/main/main.exe --budget 100000 --timeout 5   --repetitions 1 --skip-minisat   --json _build/graph-evidence/PERF-09/full-D.json
```

后续若要继续收敛差距，需要算法级改动（例如 chronological backtracking、更强的 proof-safe 预处理，或重启与学习库的联合策略），并重新在 119 上判定；不在本轮范围内。

## 14. PERF-09 watch 表直接索引优化

日期：2026-12-04。改动仅 `src/solver.mbt`：`SearchState.watches` 从 `HashMap[Int32, Array[Int32]]` 改为按 `lit_code = variable*2 + negated` 直接索引的 `WatchTable`（`Array[Array[Int32]?]`，空槽为 `None`，按需扩容）。watch 列表内部顺序、子句下标、trail 与传播顺序保持不变，因此 result、model、全部 stats、UNKNOWN reason 与 DRUP 输出逐字节一致；默认 A/B 6/6、158 项测试、`php_8_7` 默认与 inprocessing 证书 SHA 均与优化前相同。

固定冲突预算吞吐（同机、2 次取中位数，`time.perf_counter` 包裹进程）：

| 实例 | budget | 冲突 | 优化前 wall | 优化后 wall | 变化 |
| --- | ---: | ---: | ---: | ---: | ---: |
| php_8_7 | 100000 | 8497 | 200.0 ms | 191.5 ms | −4.3% |
| 20180321…1120.cnf | 50000 | 50001 | 2089.0 ms | 1978.4 ms | −5.3% |
| 9dlx…sat04-717.cnf | 30000 | 30001 | 20658.0 ms | 19288.3 ms | −6.6% |

新旧二进制交替复测同样为 −4.0% 到 −6.8%，冲突数三轮完全一致。

全量 119（100k/5s）仍为 22 solved（19 SAT / 3 UNSAT / 96 UNKNOWN / 1 watchdog），无新增判定、无已解退化；PAR-2 本次测得 976.93s。基线 980.13s 来自不同时间的运行，机器负载不同，**不能**把这 0.33% 当作优化收益；已解实例的墙钟差异同样受运行时段影响，文档只把固定预算对比作为吞吐证据。

已知边界：`for_each` 目前线性扫描 `2*max_var+2` 个槽位；最大变量实例（301759）与 9dlx 系列未出现 solved 回归，但极端稀疏公式可改用“仅遍历非空 key”的列表进一步降低精简扫描成本。白盒测试仍传入 `HashMap`，因此保留一个仅测试使用的 `WatchStore` 实现；生产热路径只实例化为 `WatchTable`。

复现：

```bash
python -I -B scripts/bench_public.py --manifest _build/graph-evidence/PERF-09/full.json   --cli _build/native/release/build/cmd/main/main.exe --budget 100000 --timeout 5   --repetitions 1 --skip-minisat   --json _build/graph-evidence/PERF-09/full-watchtable.json
```

## 15. PERF-09 时段回溯（chronological backtracking）筛选（no-change）

日期：2026-12-04。目标：在同第 13/14 节的 119 固定实例、`budget=100000`、`timeout=5s`、`repetitions=1`、`--skip-minisat` 配置下，solved 从 22 提到至少 24，已解实例不退化，PAR-2 不超过基线 +2%。机器与工具链同第 13 节（Windows 11 AMD64，moonc `1.0.0-rc1+3c0520448`）。

候选实现（仅 `src/solver.mbt`，不新增公开 API/CLI 参数）：冲突分析（含递归最小化与回溯层重算）之后，若学习子句 LBD 严格大于阈值且标准回跳满足 `backtrack_level < decision_level - 1`（非断言场景，至少跨越一个决策层），把回跳目标改为 `decision_level - 1`，只撤销原冲突层并保留中间层赋值。first-UIP 学习子句除断言文字外都位于 `<= backtrack_level` 层，因此回退到 `decision_level - 1` 后其余文字仍为假、断言变量（原冲突层）被撤销后重新入队，学习子句在新层仍是断言子句；trail 分层、`levels`、`reasons`、watches 与原因链不变量不变，默认路径仅由该回跳目标改变搜索路径。为保持 opt-in `hard_max_learnts` 的既有语义（CB 保留的中间层瞬态原因链会锁定学习子句），硬上限精简在首次无法降到上限以下时先撤销到根层解除瞬态锁定、再精简一次，仍返回 `Unknown`；`hard_max_learnts=0` 的默认路径不经过该分支。

筛选集为 20 个分层 UNKNOWN 实例（`_build/graph-evidence/PERF-09/subset.json`），基线 20/20 仍 UNKNOWN、PAR-2 200.0s、总冲突 1,188,559。各变体单独构建 release CLI，测量后回退：

| 变体 | 触发条件 | 20 例总冲突 | 相对基线 | 逐例冲突 下降/持平/上升 | solved |
| --- | --- | ---: | ---: | ---: | ---: |
| CB-4 | LBD > 4，跨 ≥1 层 | 1,380,073 | +16.1% | 0 / 4 / 16 | 0 |
| CB-8 | LBD > 8，跨 ≥1 层 | 1,281,336 | +7.8% | 0 / 5 / 15 | 0 |
| CB-2+2 | LBD > 2，跨 ≥2 层 | 1,341,367 | +12.9% | 2 / 4 / 14 | 0 |
| CB-4cap | LBD > 4，跨 ≥1 层且距离 ≤4 | 1,293,780 | +8.9% | 0 / 4 / 16 | 0 |

所有变体在 20 例上均未产生新判定；逐例看冲突普遍上升，说明保留中间层带来的额外决策与传播超过了其节省的工作量。CB-4 在基线已解的 22 例上单独回归：19 SAT / 3 UNSAT / 0 UNKNOWN，无已解实例退化。22 例 PAR-2 总和 10.13s（PERF-08，watch 表优化前）对 7.38s（CB-4，watch 表优化后）；同代码态第 14 节为 6.93s，因此该差异不能归因于 CB，也不表示收益。

取冲突增幅最小的 CB-8 进入全量 119：19 SAT / 3 UNSAT / 96 UNKNOWN / 1 watchdog，solved 22/119；PAR-2 978.84s 对基线 980.13s（−0.13%，墙钟噪声内）；逐例 status 变化 0；总冲突 4,915,482 对基线 4,327,948（+13.6%，单次运行值；同代码态重复运行总冲突在 4.05M–4.80M 间波动，跨运行不可直接比较，吞吐结论以 20 例固定预算表为准），没有跨过任何判定边界。

候选完整性检查：`php_8_7` 默认与 `--inprocessing` 的 DRUP 均有留存证书，并经 `scripts/check_drup.py` 独立验证（默认 `VERIFIED: 6879 additions, 5576 deletions`，inprocessing `VERIFIED: 6879 additions, 6299 deletions`）。候选阶段的 `moon test` 与 `check_determinism` 没有留存日志，因此不作为独立证据，也不再声称其通过；回退后无法重放候选二进制。

结论：CB 在该求解器的 5s/100k 配置下没有带来 solved 增益，反而使冲突吞吐一致下降；未达到 solved≥24 的目标。全部代码改动已回退，`src/solver.mbt` 与提交 `b1aff42` 一致，默认行为、统计与证明输出不变；回退后 `moon test --target native` 158/158 通过。

回退后的验收全量（同一命令，输出 `full-final.json` / `full-final.md`）：19 SAT / 3 UNSAT / 96 UNKNOWN / 1 watchdog，solved 22/119，PAR-2 977.34s，对基线逐例 status 变化 0；`php_8_7` 默认与 `--inprocessing` 的 DRUP 重新验证通过（`VERIFIED: 8497 additions, 7700/7717 deletions`）。当前回退树另行验证 `moon test` 158/158 与 `check_determinism.py --runs 3` 3/3（证据在 `_build/graph-evidence/PERF-09/check/`）；这只证明回退树，不证明候选实现。`repetitions=1` 时 `bench_public` 的 `deterministic` 字段按定义恒真，不作为确定性证据。

复现：

```bash
python -I -B scripts/bench_public.py --manifest _build/graph-evidence/PERF-09/subset.json   --cli _build/native/release/build/cmd/main/main.exe --budget 100000 --timeout 5   --repetitions 1 --skip-minisat   --json _build/graph-evidence/PERF-09/subset-cb8.json
python -I -B scripts/bench_public.py --manifest _build/graph-evidence/PERF-09/full.json   --cli _build/native/release/build/cmd/main/main.exe --budget 100000 --timeout 5   --repetitions 1 --skip-minisat   --json _build/graph-evidence/PERF-09/full-cb8.json
python -I -B _build/graph-evidence/PERF-09/compare_full.py _build/graph-evidence/PERF-08/run/raw-results.json _build/graph-evidence/PERF-09/full-cb8.json
```

## 16. PERF-10 等价文字替换（ELS）预处理筛选（no-change）

日期：2026-12-05。目标：在 119 固定实例、`budget=100000`、`timeout=5s`、`repetitions=1`、`--skip-minisat` 配置下，用 proof-safe 的等价文字替换（ELS）在搜索前压缩公式，把 solved 从 22 提到至少 24，已解实例不退化，PAR-2 不超过基线 +2%。机器与工具链同第 13/15 节（Windows 11 AMD64，moonc `1.0.0-rc1+3c0520448`）。

候选实现（`src/els.mbt` 新增 + `src/solver.mbt` 一处调用，不新增公开 API/CLI 参数；增量 `Solver` 路径不经过 `solve_core`，行为保持不变）：对一次性求解入口（`solve`/`solve_with_assumptions`/`solve_without_proof`/`solve_with_drup`，均在 `solve_core` 中，`budget=0` 跳过）在 `normalize_clauses` 之前，从原始二元子句（去重后恰两个不同文字、非重言）建蕴含图，迭代 Tarjan 求强连通分量；同一分量内（且不含互补文字，否则公式必然 UNSAT、放弃替换原样交回求解器）以编号最小节点为代表，把非代表文字统一替换为代表。证明安全：按 BFS 生成树顺序，对每个被替换文字 `u`（代表 `rep`）发出 `(¬u ∨ rep)`、`(¬rep ∨ u)` 两条 RUP learn 行；替换后的子句以 RUP 新增并删除原句；替换后变成重言的子句直接删除。代表文字与等值子句保留在输出公式中，保证模型一致（`v ↔ rep`），因此 SAT 模型直接满足原始公式（`validate_model` 用原始输入校验）。

候选阶段各项检查均留存原始日志（均在 `_build/graph-evidence/PERF-10/` 下）：
- `moon test` 三目标 164/164 通过：`logs/moon-test-native.log`、`logs/moon-test-wasm-gc.log`、`logs/moon-test-js.log`；三目标 release 构建成功：`logs/build-native-release.log`、`logs/build-wasm-gc-release.log`、`logs/build-js-release.log`。
- DRUP 证书：`Steiner-9-5`、`Break`、`els_unsat`、`els_big3` 经 `scripts/check_drup.py` 与 `drat-trim` 双重验证通过；`hwmcc10-...-tseitin` 仅 `drat-trim` 单验（`check_drup` 未完成，`cert/hwmcc.check_drup.out` 为空）——见 `logs/cert-verification.log`。ELS 触发的构造实例：`cert/els_unsat.cnf`（18 增 11 删）、`cert/els_big3.cnf`（1600 文字替换，3201 增 1600 删），证书在 `cert/`。
- 确定性 `scripts/check_determinism.py --runs 3` 3/3 一致（含 ELS 触发的 `driverlog1_v01a`、`ferry5_v01i` 与 `18_1`）：`logs/check_determinism.log`。
- 候选源码留档：`candidate-src/`（`els.mbt`、`els_wbtest.mbt`、`solver.mbt.diff`）。
- ELS 触发分析（119 例中 26 例存在等价文字）：`els-analysis.txt`。

20 例分层 UNKNOWN 筛选（清单 `_build/graph-evidence/PERF-09/subset.json`；结果 `subset-els.json`，日志 `logs/subset-run.log`）：

| 变体 | solved | 总冲突 | PAR-2 |
|---|---:|---:|---:|
| 基线（PERF-08） | 0 | 1,138,558 | 200.0s |
| ELS 候选 | 0 | 1,088,313 | 200.0s |

筛选集 20/20 仍 UNKNOWN，未产生任何新判定。

全量 119（候选 `full-final.json`，基线 `PERF-08/run/raw-results.json`；`compare_full.py` 输出见 `logs/compare_full.log`。因本轮用 `--instance` 逐例运行导致实例名缺 `.cnf` 后缀，比对改用名称归一化后的 `full-final-normalized.json`）：

| 指标 | 基线 | ELS 候选 |
|---|---:|---:|
| SAT / UNSAT / UNKNOWN / watchdog | 19 / 3 / 96 / 1 | 19 / 3 / 96 / 1 |
| solved | 22 | 22 |
| 总冲突 | 4,327,948 | 4,333,133 |
| PAR-2 | 980.13s | 978.69s |

逐例：gained 0、lost 0、status 变化 0；PAR-2 相对基线 −0.15%（墙钟噪声内），未超过 +2%。候选在基线已解的 8 个 ELS 触发实例（depots2、driverlog1_v01a、driverlog1_v01i、ferry10、ferry5、ferry6、AProVE09-01、AProVE09-03）上全部保持 solved，无退化（AProVE09-03：replaced=15606，基线 sat、534 conflicts，见 `els-analysis.txt:9`）。

结论：ELS 在本求解器的 5s/100k 配置下未带来 solved 增益，solved 仍为 22，未达到契约第 5 条 `solved≥24` 的目标。已按契约在分支 `perf-10-els` 内回退全部候选代码（`src/solver.mbt` 恢复到 `1497372`，删除 `src/els.mbt`、`src/els_wbtest.mbt`）；回退后 `moon test --target native` 158/158 通过（`logs/moon-test-native-reverted.log`），默认行为、统计与证明输出不变。本节仅保留 no-change 记录与证据，不推送、不合回 main。

复现（候选阶段，release CLI 来自 worktree `_build/graph-evidence/PERF-10/wt`）。注意：worktree 的 release CLI 已随回退重新构建为无 ELS 版本；要复现候选结果，需先把 `candidate-src/els.mbt`、`candidate-src/els_wbtest.mbt` 与 `candidate-src/solver.mbt.diff` 应用到 `1497372`，再 `moon build --release --target native` 重建，然后执行：

```bash
python -I -B scripts/bench_public.py --manifest _build/graph-evidence/PERF-09/subset.json --cli _build/graph-evidence/PERF-10/wt/_build/native/release/build/cmd/main/main.exe --budget 100000 --timeout 5 --repetitions 1 --skip-minisat --json _build/graph-evidence/PERF-10/subset-els.json
python -I -B scripts/bench_public.py --manifest _build/graph-evidence/PERF-09/full.json --cli _build/graph-evidence/PERF-10/wt/_build/native/release/build/cmd/main/main.exe --budget 100000 --timeout 5 --repetitions 1 --skip-minisat --json _build/graph-evidence/PERF-10/full-final.json
python -I -B _build/graph-evidence/PERF-09/compare_full.py _build/graph-evidence/PERF-08/run/raw-results.json _build/graph-evidence/PERF-10/full-final-normalized.json
```


## 17. N2 传播内层等价 blocker 缓存（no-change）

日期：2026-12-07。实验分支 `task/N2`（基线 `426610f`），候选只改 `src/solver.mbt`，并新增 `src/watch_test.mbt` 回归。119 全量门槛未达 solved≥24，按契约整体回退；本仓库只提交本节 no-change 记录，候选差异与全部日志留在 `_build/graph-evidence/N2/`。

实验内容：`WatchTable` 为每个子句缓存当前两条被监视文字（与子句 `literals[0]`/`[1]` 同步的等价 blocker 缓存）。`propagate` 对被触发条目先读缓存判断“另一条 watch 是否已真”，已满足的子句不再装载子句体；同时把 `lit_code(negate_lit(...))`、`lit_value(...)` 的逐条目重复计算改为每段一次 `falsified` 解码与直接赋值表读取。迁移 watch 时同步更新缓存，学习库精简/原句区右移时同步搬移/平移；增量 API 附加的子句以 `variable == 0` 占位、首次传播时回填。

语义与回归（`task/N2` 工作树实测）：

| 检查 | 结果 |
| --- | --- |
| `moon test --target native`（含新增白盒/黑盒回归） | 167/167 通过（原 160 全过） |
| `moon test --target wasm-gc --release` | 165/165 通过（原 158 全过） |
| `moon test --target js` | 165/165 通过（原 158 全过） |
| 默认 A/B（formula_sat、formula、search、php_7_6、random_3sat、depot） | 6/6 result+stats 逐字段一致（忽略 peak_rss_kb） |
| `php_8_7` 默认 `--json` | result+stats 与 `PERF-05/main-review/php_8_7.default.json` 一致 |
| `php_8_7` 默认 `--drup` | SHA-256 `1ab22e43…` = `TRUST-01/default-budget-php_8_7/00-php_8_7.cnf.drup`；`check_drup` VERIFIED 8497/7700 |
| `php_8_7 --inprocessing --drup` | SHA-256 `6b48bbb0…` = `PERF-05/main-review/final.1.drup`；`check_drup` VERIFIED 8497/7717 |
| `check_determinism.py --runs 3`（formula_sat、php_7_6、php_8_7、random_3sat） | deterministic |
| 增量 `add_clause` | `bench_incremental` EXIT=0；`incremental_test`、`incremental_sequence_test` 全过 |
| SAT 模型 | 新黑盒回归与既有测试均 `satisfies` |

固定预算吞吐（`--budget 100000 --timeout-ms 5000 --json`；对照为基线 HEAD `426610f` 构建，两二进制交替各 2 次取墙钟中位数，`time.perf_counter` 包裹进程）：

| 实例 | 对照墙钟中位数 | 候选墙钟中位数 | 墙钟变化 | 对照冲突（2 次） | 候选冲突（2 次） |
| --- | ---: | ---: | ---: | --- | --- |
| AProVE09-05 | 5145.0 ms | 5080.9 ms | −1.2% | 6913 / 8193 | 13569 / 13825 |
| AProVE09-07 | 5127.8 ms | 5106.8 ms | −0.4% | 3841 / 6145 | 10497 / 9473 |
| countbitssrl016 | 5052.7 ms | 5066.7 ms | +0.3% | 11777 / 10241 | 23041 / 28417 |
| queen8-8-9 | 3053.9 ms | 1849.3 ms | −39.5% | 100001 / 100001 | 100001 / 100001 |
| mdp-28-14-sat | 5046.8 ms | 5035.7 ms | −0.2% | 33878 / 29441 | 71425 / 50433 |
| php_8_7 | 383.2 ms | 213.2 ms | −44.4% | 8497 / 8497 | 8497 / 8497 |
| 9dlx（sat04-717） | 5188.7 ms | 5141.3 ms | −0.9% | 3724 / 814 | 5633 / 10753 |

说明：`--timeout-ms 5000` 截断的实例墙钟由截止时间封顶，吞吐改看“同一 5 s 内完成的冲突数”。queen8-8-9 与 php_8_7 在固定冲突/求解终止下冲突数一致，墙钟分别改善 39.5% 与 44.4%；其余实例在同一 5 s 内完成的冲突数明显增加（9dlx 两次样本波动较大）。

119 全量（100k/5s/1 次，`--skip-minisat`，manifest `_build/graph-evidence/PERF-09/full.json`；基线 `_build/graph-evidence/PERF-08/run/raw-results.json`）：

| 指标 | 基线 PERF-08 | N2 候选 |
| --- | ---: | ---: |
| solved（5 s 层） | 22 | 22 |
| PAR-2（5 s 层） | 980.13 s | 974.98 s（−0.52%） |
| 新增解出 | — | 无 |
| 已解退化 | — | 无 |
| 状态变化 | — | 2 例 unknown → timeout（批量运行时超过 `bench_public.py` 的 timeout+5 s 进程看门狗；单独复测两例分别在 6.6 s / 6.1 s 内退出，与对照 7.2 s / 5.2 s 同量级，属环境抖动） |

结论：no-change。无已解退化、PAR-2 改善 0.52%，但 solved 仍为 22，未达契约要求的 solved≥24；候选代码已整体回退，未合入 `main`。候选差异见 `_build/graph-evidence/N2/candidate.patch` 与 `watch_test.mbt.snapshot`，原始日志见 `_build/graph-evidence/N2/{ab-candidate,throughput,full,test-*.log,bench-incremental.log}`。

## 18. N3 文字频次相位初始化（no-change）

日期：2026-12-07。实验分支 `task/N3`（基线 `03afe4f`），候选改 `src/solver.mbt` 与 `src/incremental.mbt`，并新增 `src/phase_test.mbt` 五项回归。119 全量门槛未达 solved≥24，且 9 个断言精确搜索路径/模型的现有测试在合法路径变化下失败；按契约回退源码，本仓库只提交本节 no-change 记录。候选差异见 `_build/graph-evidence/N3/candidate.patch` 与 `phase_test.mbt.snapshot`，全部日志见 `_build/graph-evidence/N3/`。

实验内容：在一次性 `solve_core` 建立 `SearchState` 之后、增量 `Solver` 首次安装原句时，统计输入原句每个变量的正/负文字出现次数：负出现严格多于正出现时 `saved[v]=true`（首决策赋假），否则 `saved[v]=false`（首决策赋真，与既有默认一致）。实现只做按变量下标的数组遍历，不依赖哈希迭代顺序；增量用私有 `phase_initialized` 标志只初始化一次，`clear_learnts` 后重置；未新增公开 API 或 CLI。

语义回归（候选工作树实测）：

| 检查 | 结果 |
| --- | --- |
| `moon build --target native --release` | rc=0 |
| `moon test --target native` | 165 tests, 156 passed, 9 failed（rc=2） |
| `moon test --target wasm-gc --release` | 163 tests, 154 passed, 9 failed（rc=2） |
| `moon test --target js` | 163 tests, 154 passed, 9 failed（rc=2） |
| php_8_7 默认 `--drup` + `check_drup.py` | exit 20；`VERIFIED: 17042 additions, 13690 deletions` |
| php_8_7 `--drup --inprocessing` + `check_drup.py` | exit 20；`VERIFIED: 17042 additions, 16435 deletions` |
| `check_determinism.py --runs 3`（php_7_6、php_8_7、random_3sat_n100_m420_s1） | `RESULT: deterministic`（每例 3/3 一致） |
| `bench_incremental.exe` | rc=0；增量/全新路径各轮 UNSAT/SAT 结论一致，SAT model valid，UNSAT core=[1] |

9 个失败测试都是对既定搜索路径、具体模型或冲突数的断言，相位初值改变后判定与模型仍语义正确，但这些精确期望不同；失败位置：`src/minimize_test.mbt:47`、`src/industrial_test.mbt:11`、`src/industrial_test.mbt:34`、`src/hard_limit_test.mbt:311`、`src/drup_test.mbt:25`、`src/drup_test.mbt:37`、`src/api_coverage_test.mbt:70`、`src/api_coverage_test.mbt:94`、`src/solver_wbtest.mbt:138`。新增 `src/phase_test.mbt` 覆盖多数极性、平局/默认、确定性、增量首次状态与假设路径，在 native 与 wasm-gc/js 均通过（计入上述 156/154）。

119 全量（`budget=100000`、`timeout=5s`、`repetitions=1`、`--skip-minisat`；基线 `PERF-08/run/raw-results.json`，对比工具 `PERF-09/compare_full.py`）：

| 变体 | solved | PAR-2 | gained | lost | status changes |
| --- | ---: | ---: | --- | --- | ---: |
| 基线 PERF-08 | 22 | 980.13s | — | — | — |
| N3 候选 | 22 | 979.93s | `[]` | `[]` | 0 |

候选无已解退化、PAR-2 改善 0.02%，但 solved 仍为 22，未达契约要求的 solved≥24；现有测试门槛（native/wasm-gc/js 160/158/158 全过）也未满足。因此按契约回退源码，仅保留本节记录。回退后最终树实测：

| 检查 | 结果 |
| --- | --- |
| `moon build --target native --release` | rc=0 |
| `moon test --target native` | 160 tests, 160 passed（rc=0） |
| `moon test --target wasm-gc --release` | 158 tests, 158 passed（rc=0） |
| `moon test --target js` | 158 tests, 158 passed（rc=0） |
| php_8_7 默认/`--inprocessing` DRUP | exit 20；`VERIFIED: 8497 additions, 7700/7717 deletions` |
| `check_determinism.py --runs 3` | `RESULT: deterministic` |
| `bench_incremental.exe` | rc=0 |
| 119 全量 | solved 22、PAR-2 979.56s；gained `[]`、lost `[]`、status changes 0 |

复现命令（候选阶段）：

```text
moon build --target native --release
moon test --target native
moon test --target wasm-gc --release
moon test --target js
python -I -B scripts/check_drup.py examples/bench/industrial/php/php_8_7.cnf <proof>
python -I -B scripts/check_determinism.py --runs 3 --budget 100000 --cli <cli> --instance <cnf>
python -I -B scripts/bench_public.py --manifest _build/graph-evidence/PERF-09/full.json --budget 100000 --timeout 5 --repetitions 1 --skip-minisat --json _build/graph-evidence/N3/full-final.json
python -I -B _build/graph-evidence/PERF-09/compare_full.py _build/graph-evidence/PERF-08/run/raw-results.json _build/graph-evidence/N3/full-final.json
```

结论：no-change。频次相位初始化未提高 119 的 solved 数，且改变小实例搜索路径导致 9 个现有精确期望测试失败；候选代码已整体回退，未合入 `main`。候选差异与全部日志留在 `_build/graph-evidence/N3/`。

## 19. N4 二元蕴含学习子句最小化（no-change）

日期：2026-12-07。实验分支 `task/N4`（基线 `0d9bf93`），候选只改 `src/solver.mbt`，并按契约语义化更新 `src/minimize_test.mbt`、`src/hard_limit_test.mbt`。119 全量 solved 仍为 22，未达契约要求的 solved≥24；按契约回退源码与测试，本仓库只提交本节 no-change 记录。候选差异见 `_build/graph-evidence/N4/candidate.patch` 与 `minimize_test.mbt.candidate`、`hard_limit_test.mbt.candidate` 快照，全部日志见 `_build/graph-evidence/N4/`。

实验内容：冲突分析（`analyze`）在 ccmin 递归最小化之后，对学习子句的非断言文字（下标 0 除外）做 binRes。新增私有 `BinTable`，按文字 code 索引，槽位 `code(l)` 保存所有二元子句 `(¬l ∨ x)` 的 `x`；每轮用独立 stamp 数组按当前子句成员标记，逐个删除存在二元见证的文字，删除后立即清除该文字的标记，保证后续文字不能把已删文字当作见证；反复扫描到不动点。每一步等价于用 `(¬l ∨ x)` 对当前子句做一次归结，缩短后的子句沿用原 RUP 学习输出路径。二元表在每次 `search` 开始时由当前子句库重建（一次性与增量共用，覆盖已安装原句与跨调用学习子句），搜索期新增二值学习子句时同步登记；`reduce_learnts` 不删除二值子句，inprocessing 只删除根层满足/重言的学习子句，这两类都不会同时提供冲突层上的 `l` 与 `x`，因此见证始终有效。未新增公开 API/CLI，`Statistics` 字段不变。

测试断言更新（候选工作树；契约允许的等价语义化，不删除测试、不放宽到无断言）：

| 位置 | 原断言 | 候选断言与理由 |
| --- | --- | --- |
| `src/minimize_test.mbt:47` | 固定第 7 条学习子句字符串 `"19 10 22 16 17 11 12 6 7 21 0\n"` | binRes 改变搜索路径后该具体子句失效。改为重放整条 DRUP 轨迹：每条新增子句在当时的公式上通过测试内极简 RUP 检查器，且每个非断言文字都不再存在输入二元子句或先前二值学习子句构成的二元见证（binRes 不动点）。仍保留 UNSAT、`learnt_clauses == conflicts-1`、`deleted_clauses == 0`、轨迹非空断言。 |
| `src/hard_limit_test.mbt:311` | `learnt_clause_count() <= 1` | 学习库精简契约始终保留二值学习子句，收紧 cap 后存活数可以高于 cap。改为断言：结果仍是 Unknown、存活数不超过收紧前、本次精简删除数 >0、存活数等于 `before - deleted_clauses`（无增长且计数自洽）。 |

其余测试无需改动。该候选只触发上述 2 个固定路径断言，`industrial_test.mbt`、`drup_test.mbt`、`api_coverage_test.mbt`、`solver_wbtest.mbt` 在本候选下通过，未改动。

语义回归（候选工作树实测）：

| 检查 | 结果 |
| --- | --- |
| `moon build --target native --release` | rc=0 |
| `moon test --target native` | 160 tests, 160 passed（rc=0） |
| `moon test --target wasm-gc --release` | 158 tests, 158 passed（rc=0） |
| `moon test --target js --release` | 158 tests, 158 passed（rc=0） |
| php_8_7 默认 `--drup` + `check_drup.py` | exit 20；`VERIFIED: 10729 additions, 10250 deletions` |
| php_8_7 `--drup --inprocessing` + `check_drup.py` | exit 20；`VERIFIED: 10729 additions, 10267 deletions` |
| `check_determinism.py --runs 3`（php_7_6、php_8_7、formula_sat） | `RESULT: deterministic`（每例 3/3 一致） |
| `bench_incremental.exe` | rc=0；增量/全新路径各轮结论一致，SAT model valid，UNSAT core=[1] |

119 全量（`budget=100000`、`timeout=5s`、`repetitions=1`、`--skip-minisat`；基线 `PERF-08/run/raw-results.json`，对比工具 `PERF-09/compare_full.py`）：

| 变体 | solved | PAR-2 | gained | lost | status changes |
| --- | ---: | ---: | --- | --- | ---: |
| 基线 PERF-08 | 22 | 980.13s | — | — | — |
| N4 候选（最终重编译） | 22 | 976.44s | `[]` | `[]` | 0 |

候选无已解退化、PAR-2 改善 0.38%，但 solved 仍为 22，未达契约要求的 solved≥24。php_8_7 单例冲突数由 8497 升到 10729（仍解出），说明该约简在此实例上改变搜索路径但未带来 solved 收益。按契约回退源码与测试，仅保留本节记录。回退后最终树实测：

| 检查 | 结果 |
| --- | --- |
| `moon build --target native --release` | rc=0 |
| `moon test --target native` | 160 tests, 160 passed（rc=0） |
| `moon test --target wasm-gc --release` | 158 tests, 158 passed（rc=0） |
| `moon test --target js --release` | 158 tests, 158 passed（rc=0） |
| php_8_7 默认 `--drup` + `check_drup.py` | exit 20；`VERIFIED: 8497 additions, 7700 deletions` |
| php_8_7 `--drup --inprocessing` + `check_drup.py` | exit 20；`VERIFIED: 8497 additions, 7717 deletions` |
| `check_determinism.py --runs 3` | `RESULT: deterministic` |
| `bench_incremental.exe` | rc=0 |
| 119 全量 | solved 22、PAR-2 978.20s；gained `[]`、lost `[]`、status changes 0 |

复现命令（候选阶段）：

```text
moon build --target native --release
moon test --target native
moon test --target wasm-gc --release
moon test --target js --release
python -I -B scripts/check_drup.py examples/bench/industrial/php/php_8_7.cnf <proof>
python -I -B scripts/check_determinism.py --runs 3 --budget 100000 --cli <cli> --instance <cnf>
python -I -B scripts/bench_public.py --manifest _build/graph-evidence/PERF-09/full.json --budget 100000 --timeout 5 --repetitions 1 --skip-minisat --json _build/graph-evidence/N4/full-final.json
python -I -B _build/graph-evidence/PERF-09/compare_full.py _build/graph-evidence/PERF-08/run/raw-results.json _build/graph-evidence/N4/full-final.json
```

结论：no-change。二元蕴含学习子句最小化未提高 119 的 solved 数（22），虽无已解退化且 PAR-2 微降 0.38%，仍不满足 solved≥24 的采纳门槛；候选代码与测试已整体回退，未合入 `main`。候选差异与全部日志留在 `_build/graph-evidence/N4/`。

## 20. N5 扁平 Int32 子句存储

日期：2026-12-07。实验分支 `task/N5`（基线 `6463a5e`），候选改 `src/solver.mbt`、`src/incremental.mbt`、`src/inprocessing.mbt`，并按契约对 `src/solver_wbtest.mbt` 做等价语义更新。全部构建、测试、A/B 与 119 日志见 `_build/graph-evidence/N5/`。

实验内容：求解器内部用打包存储 `ClauseStore` 替换 `Array[Clause]`：全部文字以 `lit_code` 连续存放在 `literals: Array[Int32]`，用 `offsets`/`lengths` 定位子句切片，`learnt` 与 `lbds` 平行。原句区/学习区边界仍由 `first_learnt` 维护，watch 表与原因链仍只存子句下标；`propagate` 通过 offsets/lengths 直接读文字，不再经过 `Clause` 与 `Literal` 对象层。`reduce_learnts`/`inprocessing_learned` 删除时同步压缩打包存储并重映射 watch/reason；增量 `reserve_originals` 用空槽插入原句区，`add_clause`、`clear_learnts`、`reset` 均已改为打包存储路径；有界预处理仍在 `Array[Clause]` 上运行，结果再导入打包存储，语义不变。未新增公开 API/CLI，`Statistics` 字段不变。

白盒测试等价更新（契约允许）：`src/solver_wbtest.mbt` 直接构造/断言旧 `Array[Clause]` 内部表示，现改为用 `ClauseStore::from_clauses` 构建同一输入，并把 `lit_value` 断言改为等价的 `lit_value_code(assign, lit_code(...))`；断言的文字顺序、watch 列表、reduce 后子句内容与原因/watch 下标均保持原值。

语义回归（候选工作树实测）：

| 检查 | 结果 |
| --- | --- |
| `moon build --target native --release` | rc=0 |
| `moon test --target native` | 160 tests, 160 passed（rc=0） |
| `moon test --target wasm-gc --release` | 158 tests, 158 passed（rc=0） |
| `moon test --target js` | 158 tests, 158 passed（rc=0） |
| 默认 A/B 6 文件（`PERF-05/ab/compare_default.py`） | result+stats 全部一致；忽略 `peak_rss_kb` 后完整 JSON（含 SAT model）逐字段一致 |
| php_8_7 默认 `--drup` + `check_drup.py` | exit 20；SHA-256 `1ab22e43…` 与基线一致；`VERIFIED: 8497 additions, 7700 deletions` |
| php_8_7 `--drup --inprocessing` + `check_drup.py` | exit 20；SHA-256 `6b48bbb0…` 与基线一致；`VERIFIED: 8497 additions, 7717 deletions` |
| `check_determinism.py --runs 3`（php_7_6、php_8_7、formula_sat） | `RESULT: deterministic`（每例 3/3 一致） |
| `bench_incremental.exe` | rc=0；增量/全新路径各轮 decisions/propagations/conflicts 与基线日志一致，SAT model valid，UNSAT core=[1] |

固定预算 7 例 A/B（`budget=100000`，timeout 设为 600s 使每例都达到同一冲突预算或同一结论，因此冲突数可逐值比较；control 为基线 HEAD release 二进制，candidate 为候选 release 二进制，交替 2 次）：

| 实例 | 冲突数（control = candidate） | control 墙钟中位数/ms | candidate 墙钟中位数/ms | 改善 |
| --- | ---: | ---: | ---: | ---: |
| `AProVE09-05.cnf` | 18,879 | 13,482.2 | 2,140.2 | 84.13% |
| `AProVE09-07.cnf` | 17,447 | 13,312.7 | 2,702.1 | 79.70% |
| `countbitssrl016.cnf` | 100,001 | 40,557.8 | 14,113.0 | 65.20% |
| `mdp-28-14-sat.cnf` | 100,001 | 13,798.0 | 4,351.1 | 68.47% |
| `queen8-8-9.cnf` | 100,001 | 2,731.1 | 971.6 | 64.42% |
| `php_8_7.cnf` | 8,497 | 197.6 | 81.9 | 58.55% |
| `9dlx_vliw_at_b_iq1.used-as.sat04-717.cnf` | 100,001 | 58,566.5 | 10,624.6 | 81.86% |

7 例全部冲突数一致，`Statistics`、UNKNOWN reason 与 SAT model 逐字段一致；墙钟改善中位数 **68.47%**，高于 10% 门槛。

119 全量（`budget=100000`、`timeout=5s`、`repetitions=1`、`--skip-minisat`；基线 `PERF-08/run/raw-results.json`，对比工具 `PERF-09/compare_full.py`）：

| 变体 | solved | PAR-2 | gained | lost | status changes |
| --- | ---: | ---: | --- | --- | ---: |
| 基线 PERF-08 | 22 | 980.13s | — | — | — |
| N5 候选 | 24 | 958.44s | `AProVE09-05.cnf`、`AProVE09-07.cnf` | `[]` | 3 |

结论：采纳。打包存储不改变任何默认搜索路径的判定：6 文件 A/B 与两份 php_8_7 证书均与基线逐字节一致；在 5 s 墙钟限制下，BCP 单位成本下降使 `AProVE09-05.cnf`、`AProVE09-07.cnf` 两例在预算内解出，119 solved 由 22 提升到 24，无已解退化，PAR-2 由 980.13 s 降至 958.44 s。候选代码与本节记录提交到 `task/N5`；全部日志与候选差异留在 `_build/graph-evidence/N5/`。

## 21. N6 专用二元蕴含 BCP（no-change）

日期：2026-12-07。实验分支 `task/N6`（基线 `939807e`，含 N5 扁平存储）。候选只改 `src/solver.mbt`、`src/incremental.mbt`，未新增公开 API/CLI，`Statistics` 字段不变。全部构建、测试、A/B 与 119 日志以及候选补丁见 `_build/graph-evidence/N6/`（`candidate.patch`，SHA-256 `e3dd6515…`）。

实验内容：维护按文字编码索引的二元蕴含表，对每个二元子句 `(a ∨ b)` 存 `a false → b` 与 `b false → a` 两条边（其他文字 + 子句下标）；`propagate` 在处理每个 trail 赋值时先消费二元蕴含（未赋值则以该子句为 reason 入队，其他文字为假则立即冲突），再扫描长子句 watch。二元子句不再进入长子句 watch：初始化、增量 `attach_original`、学习到二值时均跳过 watch，学习到二值立即登记；`reduce`/`inprocessing` 压缩后与增量追加后从 `ClauseStore` 整体重建二元表，避免引用已删子句。白盒测试无需修改：`propagate` 新增可选参数默认 `None`，旧调用语义不变。

调试记录：最初版本二元表从空表按文字 code 递增扩容，`reduce` 每次重建都要整表复制，9dlx 上呈 O(n²)，首轮 9dlx 跑 600 s 仅到 88,065 冲突且后续进程启动失败；改为按已知 `max_var` 一次定容并对学习新变量倍增扩容后，9dlx 三次稳定退出 1（UNKNOWN，100,001 冲突），墙钟 8.97/10.45/9.24 s。

语义回归（候选工作树实测）：

| 检查 | 结果 |
| --- | --- |
| `moon build --target native --release` | rc=0 |
| `moon test --target native` | 160 tests, 160 passed（rc=0） |
| `moon test --target wasm-gc --release` | 158 tests, 158 passed（rc=0） |
| `moon test --target js --release` | 158 tests, 158 passed（rc=0） |
| php_8_7 默认 `--drup` + `check_drup.py` | exit 20；`VERIFIED: 8421 additions, 7714 deletions` |
| php_8_7 `--drup --inprocessing` + `check_drup.py` | exit 20；`VERIFIED: 8421 additions, 7731 deletions` |
| `check_determinism.py --runs 3`（formula_sat、php_7_6、php_8_7、random_3sat） | `RESULT: deterministic` |
| `bench_incremental.exe` | rc=0；SAT model valid、UNSAT core=[1]，增量/全新路径各轮结论正确 |
| 9dlx 预算 100k ×3 | exit 1/1/1；conflicts 100001；decisions/propagations 一致 |

固定预算 7 例（`budget=100000`，timeout 600 s 使每例达到同一冲突预算或同一结论；候选 release 二进制，3 次中位墙钟；按契约冲突数不要求与基线一致）：

| 实例 | 结论 | 冲突数 | 墙钟中位数/ms |
| --- | --- | ---: | ---: |
| `AProVE09-05.cnf` | SAT | 34,287 | 4,086.0 |
| `AProVE09-07.cnf` | SAT | 52,599 | 6,709.5 |
| `countbitssrl016.cnf` | UNSAT | 79,822 | 10,012.7 |
| `mdp-28-14-sat.cnf` | UNKNOWN（100k） | 100,001 | 3,203.6 |
| `queen8-8-9.cnf` | UNKNOWN（100k） | 100,001 | 925.5 |
| `php_8_7.cnf` | UNSAT | 8,421 | 80.1 |
| `9dlx_vliw_at_b_iq1.used-as.sat04-717.cnf` | UNKNOWN（100k） | 100,001 | 9,244.0 |

119 全量（`budget=100000`、`timeout=5s`、`repetitions=1`、`--skip-minisat`；基线 `_build/graph-evidence/PERF-09/full-merged-n5.json`，对比工具 `_build/graph-evidence/PERF-09/compare_full.py`）：

| 变体 | solved | PAR-2 | gained | lost | status changes |
| --- | ---: | ---: | --- | --- | ---: |
| 基线 N5 合并态 | 24 | 957.15 s | — | — | — |
| N6 候选 | 23 | 967.44 s | `[]` | `AProVE09-07.cnf` | 1 |

结论：不采纳，候选回退，本节仅留 no-change 记录。二元表使传播顺序改变导致搜索轨迹漂移：`AProVE09-07.cnf` 冲突数由基线解出所需的 17,447 升至 52,599，在 5 s 墙钟内不能解出；119 solved 由 24 降到 23，出现已解退化，不满足“solved ≥25、无已解退化”的采纳门槛（PAR-2 967.44 s 虽低于 957.15×1.02 = 976.29 s，但不能弥补退化）。候选补丁与全部日志保存在 `_build/graph-evidence/N6/`，源码树保持基线实现。
## 22. N7 学习库分族策略 + blocker 内联（采纳，26/119）

日期：2026-12-07。基于 N5 合并态 `939807e`（119 solved=24，PAR-2 957.15s）。候选只改
`src/solver.mbt`、`src/incremental.mbt` 与测试文件，未新增公开 API/CLI/统计字段。


**门槛校准（operator 决定，2026-12-07）**：原契约的 `solved>=27 且 PAR-2<=928.98s` 在
固定 `2×timeout` 计分下不可达——26 解时未解 93 例已计 930s，超过 928.98s；27 解时也未解
92 例计 920s，留给全部已解实例的墙钟和只有 8.98s，而基线 24 解已占 7.152s，新增 3 解
（countbitssrl016 约 2.2s、queen 约 2.5–4s、mdp 至少 4s）必然超出。经 operator 校准：
采纳门槛改为 **solved>=26、lost=0、timeout=0，native/wasm-gc/js 测试、DRUP/check_drup
与确定性检查通过**；PAR-2 作为报告值不设门槛。候选 `ba06925` 满足校准后门槛，已合并。

实验内容：

1. **学习库分族策略**：按原始子句数分流。`original_count > 20000` 的大公式沿用基线
   激进删除（重启时每 500 次冲突删除全部 `LBD>4` 学习子句）；`original_count <= 20000`
   的小公式只保留最新 20000 条，超过软上限时按 LBD 从高到低裁剪。依据：大公式的传播
   成本已被原句主导，20k 学习库会明显拖慢单位冲突；小公式则以学习子句质量决定搜索路径。
2. **blocker 内联**：watch 表项由单个子句下标改为 `[子句下标, blocker_code]` 二元组；
   blocker 为真时跳过 `offsets/lengths/literals` 读取，保留 watch。小公式启用，
   大公式传自身 code 使快路径永不命中（复现基线轨迹）。该路径不改变单步传播结果，
   但会改变 watch 迁移时机，搜索轨迹随之变化。
3. **精简线性选择**：存活数通常只比上限高 1，原实现对近 2 万条候选全排序；改为
   `remove_count <= 64` 时线性选择前 k 名（与全排序前 k 名集合一致）。
4. **截止检查**：冲突侧截止检查间隔 256→16，避免长冲突实例越过 10s 看门狗。

固定预算 5 例（`budget=100000`，timeout 60s 使每例到达结论或预算）：

| 实例 | 基线 24/119 | 候选 |
| --- | --- | --- |
| `AProVE09-05` | SAT 18,879 | SAT 18,879（完全一致） |
| `AProVE09-07` | SAT 17,447 | SAT 17,447（完全一致） |
| `countbitssrl016` | UNKNOWN（5s 47.6k） | UNSAT 11,791 |
| `queen8-8-9` | UNKNOWN（>2M） | SAT 59,701 |
| `mdp-28-14-sat` | UNKNOWN（100k） | UNKNOWN（>1,187,073 冲突/150s） |

119 全量（`budget=100000`、`timeout=5s`、`repetitions=1`、`--skip-minisat`）：

| 变体 | solved | PAR-2 | gained | lost |
| --- | ---: | ---: | --- | --- |
| 基线 N5 合并态 | 24 | 957.15 s | — | — |
| 候选 I（仅保留策略，无 blocker） | 25 | 953.48 s | `countbitssrl016`、`queen8-8-9` | `AProVE09-07` |
| 候选 L（保留 + blocker，无分族） | 25–26 | 946.62 s | 同上 | 大公式临界时丢失 `AProVE09-05/07` |
| **候选最终（分族 + blocker）** | **26** | **948.46 s** | `countbitssrl016`、`queen8-8-9` | **无** |

结论：采纳（经 operator 校准门槛）。119 solved 24→26，PAR-2 957.15→948.46s（复核
独立复跑 943.74s），无已解退化，`timeout=0`。三个目标实例中 `countbitssrl016`、
`queen8-8-9` 关闭；`mdp-28-14-sat` 在本内核下需要 >1,187,073 冲突，远超 100k 预算，
5s/100k 内不可达，差额由 N8 节点追踪。MiniSat22 在本机当前状态下 5s 内也不再解出该实例
与 `countbitssrl016`（15s 宽限下 5.8–7.6s）。
## 23. N8 mdp-28-14-sat 搜索策略（no-change）

日期：2026-12-07。实验分支 `task/N8`（基线 `a5c044e`，含 N7 采纳与 N9 文档刷新）。
候选只在 `src/solver.mbt` 加一个编译期变体开关，覆盖重启（仅 Luby / 仅 LBD / Luby 单位
512）、变量衰减（0.85 / 0.99）、EMA（alpha=0.4）、LBD 阈值（0.9）。未新增公开 API，
未改默认路径；全部变体构建为独立二进制 `main-v0..v7.exe`。

`mdp-28-14-sat` 上 `budget=100000`、`timeout=60s` 的确定性对照：

| 变体 | 含义 | 结果 | conflicts | decisions |
| --- | --- | --- | ---: | ---: |
| v0 | 基线（无变体） | unknown | 100,001 | 106,326 |
| v1 | 仅 Luby 重启（关 LBD） | unknown | 100,001 | 106,326 |
| v2 | 仅 LBD 重启（关 Luby） | unknown | 100,001 | 101,051 |
| v3 | Luby 单位 512 | unknown | 100,001 | 102,190 |
| v4 | 变量衰减 0.85 | unknown | 100,001 | 108,387 |
| v5 | 默认 EMA alpha 0.4 | unknown | 100,001 | 104,400 |
| v6 | LBD 阈值 0.9 | unknown | 100,001 | 106,326 |
| v7 | 变量衰减 0.99 | unknown | 100,001 | 106,139 |

结论：不采纳，候选整体回退，本节仅留 no-change 记录。八个变体都在 100k 预算内耗尽，
无一到达解点；此前 150s 探针实测该实例需 >1,187,073 冲突（N7 证据
`mdp-probe.txt`）。重启/衰减/EMA/LBD 阈值这一族搜索策略（本扫描未含相位策略）不能把 mdp 的冲突路径
压低到 100k 以内。由于 mdp 在 100k 预算内不可达，本节点门槛（solved>=27）不可能由
该策略族达成，因此未对变体补跑 119 全量；文中 26 是 N7 采纳基线的数字，不是变体实测。
按契约第 5 条整体回退，源码树保持 N7 采纳态。证据：`_build/graph-evidence/N8/`（变体二进制、`logs/variant-sweep.md`、
`full-v0.json`、`candidate.patch`）。mdp 的进一步方向需要结构性编码/预处理或不同于
当前内核的搜索核心，单独留作开放项。

附注（复核记录）：`full-v0.json` 是本机负载下的 v0 119 记录，solved=25；其中 AProVE09-07
在 5s 限下为 unknown/17,169 冲突/5,035ms，同一二进制在 60s 口径下为 17,447 冲突/2.52s
解出。该 25 属计时抖动，基线与门槛数字仍取 main 的 26。扫描工作树中默认构建路径
`_build/native/release/build/cmd/main/main.exe` 在扫描期间为 v7 变体，全部结论均以显式
`main-vN.exe` 为准；证据目录为 `_build/graph-evidence/N8/`。

## 24. N10 mdp-28-14-sat 根层失败文字探测（no-change）

日期：2026-12-08。实验分支 `task/N10`（基线 `2fb1096`）。候选只在
`src/preprocess.mbt` 的 `preprocess_normalized` 中、根层单元传播之后加入有界、
确定性的根层失败文字探测：对每个未赋值变量依次尝试两个极性做一次单位传播，
冲突则其反文字作为根层单位；规模上限 20k 子句 / 5k 变量、8 轮、400k 子句扫描步，
超限或截止时间到即停止（不抛错、不改公式）。未新增公开 API，未改 budget/timeout。

`mdp-28-14-sat` 上 `budget=100000`、`timeout=60s` 的确定性对照：

| 变体 | 结果 | conflicts | preprocessed_clauses | preprocessed_literals |
| --- | --- | ---: | ---: | ---: |
| 基线 | unknown | 100,001 | 147 | 438 |
| 候选（探测） | unknown | 100,001 | 147 | 438 |

根层 49 个单元赋值后探测不到任何新的失败文字（`scan_small2.jsonl`），候选在
mdp 上与原路径的统计字段一致（`peak_rss_kb` 7756 vs 7752，内存字段不属于求解路径），
mdp 无法由此关闭。

范围更大的探测收益：对 65 个未解小实例（变量 ≤ 6000）扫描，22 个能导出失败
文字（最多 `countbitsarray02_32` 509 个、`countbitsrotate016` 63 个、
`squ_ali_s10x10_c39_abio_SAT` 46 个）。此扫描原型不带 20,000 子句上限；22 个
derived>0 实例中有 4 个超过了候选的 `PP_PROBE_MAX_CLAUSES=20_000`（
`edit_distance007_85`、`goldb-heqc-frg1mul`、`goldb-heqc-term1mul`、
`goldb-heqc-alu4mul`），即候选实际只在限内实例上会触发；mdp 在限内，结论不外推到
这些超限实例。把单位化简后的公式在 `budget=100000`、`timeout=5s` 下重跑，无一解出
（`simplified_run_5000.json`）；5 个最接近预算的未解实例（`mod2c-3cage`、
`cliquecoloring_n12_k9_c8`、`Urquhart-s3-b3`、`urquhart3_25bis`、`marg5x5`，均在
100,001 冲突处耗尽，引用 `_build/graph-evidence/PERF-10/full-final.json`）探测均
导出 0 个单位。因此探测无法把 119 solved 从 26 推到 27。

DRUP 阻塞（决定性）：候选在 `Steiner-9-5-bce.cnf` 上导出 2 个单位；对同一实例
用 `--drup` 生成的证书按**原始** CNF 校验为
`INVALID: proof line 1: addition fails RUP`，而未加探测的对照为
`VERIFIED: 33 additions`。根因是 `preprocess.mbt` 没有任何证明通道：
`preprocess_normalized` 返回的 `PreprocessResult` 只含 `clauses`、`assignments`、
`unsat` 与统计字段 `removed_clauses`、`removed_literals`，没有 `ProofOutput` 通道；
`solve_core` 把 `pre.assignments` 直接压入根层 trail 而不发出 DRUP addition，
`drup.mbt` 只发出搜索学习子句。失败文字单位本身是 RUP（假设其反文字即可单位冲突），但校验器不会
做失败文字探测，必须由求解器把该单位作为 addition 显式输出；这需要把
`ProofOutput` 穿入预处理（改 `src/solver.mbt`，可能连带 `src/drup.mbt`），超出本
节点只写 `src/preprocess.mbt` 的范围。故契约第 6 条（`--drup` 输出对应 addition）
在本写入范围内不可满足。

决定：整体回退，源码树保持基线（`src/preprocess.mbt` 无改动），本节仅留 no-change。
证据：`_build/graph-evidence/N10/`（`candidate.patch`、`mdp-baseline.json`、
`mdp-candidate.json`、`steiner-orig.drup`、`steiner-candidate.drup`、
`scratch/scan_small2.jsonl`、`scratch/simplify_out.jsonl`、
`scratch/simplified_run_5000.json`）。因契约第 6 条在本写入范围内不可满足，119
全量与 accept 未执行（`_build/graph-evidence/N10/full.json` 不存在）；结论由 mdp
零收益 + DRUP 无效两条硬证据直接否决。注：本节点相对基线 `2fb1096` 的区间提交
`db22971` 只含 `graph/graph.json`、`graph/graph.prg` 的调度改动，不属 N10 执行；
N10 提交只改 `docs/BENCHMARKS.md`。后续若重启该方向，需先扩大写入范围以打通证明
通道。

## 25. N11 递归子句最小化与学习子句 LBD 维护（no-change）

日期：2026-12-08。实验分支 `task/N11`（基线 `2fb1096`），候选代码只改
`src/solver.mbt`；按契约第 5 条补记本节。目标实例 `mdp-28-14-sat`，预算 100k。

**基线现状（先行核查）**：main 已含 MiniSat `ccmin_mode=2` 递归子句最小化
（`lit_redundant`/`minimize_learnt`）、学习时 LBD 计算、Glucose 式 LBD 重启窗口
（最近 50 条、阈值 0.7）与按 LBD 的学习库精简。因此 N11 的增量空间只剩
`analyze` 内对已存学习子句做动态 LBD 重算，以及非原因链的二元自消解。

**候选 1：Glucose 动态 LBD（全部冲突/原因子句）**。在 `analyze` 每次用当前决策层
重算参与分析的冲突子句与原因子句的 LBD，只允许下调，戳记由调用方跨冲突单调递增。
`mdp-28-14-sat` 在 budget=100000、timeout=60s 下两次均为 unknown、100,001 冲突、
106,159 决策（基线 106,326）。5 例差距集（budget=100000、timeout=5s）solved 4→3：
AProVE09-07 由 sat（17,447 冲突）退化为 unknown（24,113 冲突即触 5s），
PAR2 17.88s→28.47s。按契约“出现已解退化立即回退”，未补跑 119 全量，候选整体回退。
补丁：`_build/graph-evidence/N11/candidate/A-dynamic-lbd-all.patch`。

**候选 2：动态 LBD 仅冲突子句**。只重算冲突子句自身 LBD，减少保留集合扰动。
`mdp` 在 100k/60s 下 unknown、100,001 冲突、106,253 决策。差距集 solved 4→3：
queen8-8-9 由 sat（59,701 冲突）退化到 100,001 冲突预算耗尽；AProVE09-07 升至
39,356 冲突（仍解出），PAR2 28.44s。同样即时回退。补丁：
`_build/graph-evidence/N11/candidate/A2-dynamic-lbd-conflict.patch`。

**候选 3：二元自消解（N4 语义）**。对学习子句 C 中文字 l，若存在二元子句
`(¬l ∨ x)` 且 `x ∈ C\{l}`，则删除 l。该步语义上保持蕴含，但作为 RUP 见证有
额外条件：见证文字 x 必须仍在最终子句中。DRUP 检查从 ¬(最终子句) 出发做单位
传播，只有 x 仍为假时 `(¬l ∨ x)` 才能强制 ¬l；若 x 随后被 ccmin 删除，该步
无法作为 RUP 见证。本次实现先做二元自消解再做 ccmin，正落在这个缺口：
AProVE09-07 由 sat 误变为 unsat（8,441 冲突），`scripts/check_drup.py` 报
`INVALID: proof line 140: addition fails RUP`。补发“完整子句→最小化子句→删除
完整子句”的证明步可保 RUP，但会改变 `src/minimize_test.mbt` 的逐字 DRUP 期望，
该文件不在 N11 可写范围。按契约“DRUP/RUP 必须通过”不采纳。证据：
`_build/graph-evidence/N11/logs/ssr-dump-all.txt`、`logs/aprove07-B.drup`。
候选 3 的实现补丁未留存（`candidate/` 仅有 A/A2）；DRUP 证书、INVALID 行与
错误的 sat→unsat 足以否决。

**119 全量（回退后基线树，budget=100000、timeout=5s）**：solved=26
（sat 22 + unsat 4）、unknown=93、timeout=0、error=0、lost=0（对比 N7 基线 26）、
PAR2=940.82s、conflicts=5,509,479。`mdp-28-14-sat` 仍为 unknown（79,953 冲突/
5,019ms）。任务图验收脚本用 `s['by_timeout'][-1]` 取汇总，而该字典以字符串
`"5"` 为键，实测抛 `KeyError: -1` 并以 1 退出；直接读取 `summary.solved=26`
判定不达门槛 27。按契约整体回退并记 no-change，
源码树保持基线；`moon test --target native` 160/160 通过。证据：
`_build/graph-evidence/N11/`（`full.json`、`gap-*.json`、`logs/mdp-*.jsonl`、
`candidate/*.patch`、SSR 证明失败样本）。

结论：该策略族不能把 mdp 的冲突路径压到 100k 以内；与 N8 同向，需要结构性编码/
预处理或不同的搜索核心。

## 26. N12 确定性 WalkSAT 局部搜索预解（采纳）

日期：2026-12-08。实验分支 `task/N12`（基线 `1533faf`）。目标已改为数值门槛
**119 solved>=27、lost=0、timeout=0**（mdp-28-14-sat 转 N13）；本节点不声称解出
mdp。

**机制**：新增 `src/local_search.mbt`，在 `solve_without_proof` 启动 CDCL 前做有界
预解。固定种子 Park–Miller LCG（`state <- state * 48271 mod 2^31-1`）、固定
2,000,000 次翻转预算、稳定数组遍历顺序；未满足子句内按 `cb^(-break)`（cb=2.5）
加权抽文字，未满足子句 <=2 时以 50% 概率随机翻转子句内文字；原始单位子句固定的
变量在存在其他候选时权重置零。只对 `max_var <= 1024` 且原始子句数 `<= 20000`
的公式启用，超限即放弃。找到赋值后由 `local_model_satisfies` 对原始输入逐子句
校验，校验失败返回 `None`，绝不报告 SAT。

**集成边界**：仅 `solve_without_proof` 的普通路径在 `budget > 0` 时启用；`budget=0`
保持原 `Unknown` 语义，`bounded_preprocess=true` 走原有有界预处理，`--proof`/
`--drup`（`solve_with_internal`/`solve_with_drup`）、`solve`、增量与假设路径均不经过
预解。参数校验（负 `budget`、负 `hard_max_learnts`、非法 `ema_alpha`）仍先于预解，
错误文本与 CDCL 一致。预解命中时返回空统计（decisions/conflicts/propagations 均为 0）。

**deadline 约束**：`local_search_pre_solve` 接收调用方的 `deadline~`，入口检查一次，
翻转循环每 4096 次检查一次；超时立即返回 `None` 交回 CDCL，预解不会在超时后继续
占用墙钟。预解翻转**不计入冲突预算**，但受 deadline 约束；因此 `--budget 1` 与基线
的差异是“预解仍可解出 SAT”，而一旦超时则行为与 CDCL 一致。未设置 deadline 时，
同一输入重复运行结果、模型与统计完全一致；设置 deadline 时与既有 CDCL 一样具有
墙钟依赖。修复前后边界实测（本机，取两次较小值）：queen8-8-9 `--timeout-ms 1`
32.5ms、`100` 122.6ms；SCPC-500-15 `1` 48.4ms、`100` 133.4ms（修复前 queen 为
1448.9–1461.0ms、SCPC 1864ms）。

**119 全量**（budget=100000、timeout=5s、repetitions=1、skip-minisat）：
solved=33（sat 29 + unsat 4）、unknown=86、timeout=0、error=0、**lost=0**（基线
26 例全部保持解出）、PAR-2=873.85s（基线 940.82s）、conflicts=4,667,238。新增
7 例（基线 unknown -> sat，模型独立逐子句复核 unsatisfied=0）：
`170055892`、`170058143`、`170059081`、`170223547`、
`20180321_140826713_p_cnf_320_1120`、`20180322_164241842_p_cnf_320_1120`、
`20180322_164245263_p_cnf_320_1120`。queen8-8-9 最差 3913ms、余量 >=1087ms；
预解固定开销约 1.4–2s（2M 翻转，按实例子句密度浮动）。5 例差距集 solved=4/5，
AProVE09-05/07、countbitssrl016、queen8-8-9 保持解出，timeout=0。

**mdp-28-14-sat 现状**（未解，转 N13）：5s 口径在 68k–79k 冲突处墙钟截止；60s 口径
100,001 冲突预算耗尽；局部搜索尝试 min-break+noise、probSAT 衰减 30/40/50/60/70、
Novelty、tabu、SAPS 权重与单位子句保护（最多 50M 翻转）均停在“1 条未满足子句”。
结构探测：固定变量 1..28 后单位传播可得完整满足赋值；1,000,000 个随机 28 位输入
传播采样全部冲突，可满足输入稀疏。

**验证**：`moon test --target native` 160/160、`wasm-gc --release` 158/158、`js`
158/158 全通过；`scripts/check_determinism.py --runs 3 --budget 100000` 对
mdp-28-14-sat、170055892、queen8-8-9 均 `ok=true`；`examples/bench/php_7_6.cnf
--drup` 经 `scripts/check_drup.py` 校验 `VERIFIED: 641 additions, 0 deletions`。
本地 `moon check --deny-warn` 通过。

证据：`_build/graph-evidence/N12/`（`full-after-deadline.json`、`candidate.patch`、
`deadline-boundary.txt`、`determinism-after-deadline.json`、
`model-checks-after-deadline.txt`、测试日志、`mdp-5s.json`/`mdp-60s.json`、
`php-after-deadline.drup`）；`.graph/evidence/N12/diff.patch`、
`.graph/evidence/N12/accept.log`。

## 27. N13 mdp-28-14-sat 结构证据（no-change）

日期：2026-12-09。实验分支 `task/N13`（基线 `6bf9945`）。本节点只做结构证据与搜索
空间测量，**未改动 `src/`**。按契约第 6 条「未达门槛整体回退并写 no-change」与第 3 条
「并在 1 个实例上证明该结构确实压缩了搜索空间，再推广」，在拿不出可复现的搜索空间压缩时整体保持基线，写
no-change。证据目录 `_build/graph-evidence/N13/`（实际清单见本节末）。

**结构量化**（`analyze_mdp.py`→`structure.json`）：792 变量 / 4386 子句；子句长度
1:1、2:446、3:1171、4:2768，二元占比 10.17%；变量频次 min5/p10 7/p50 12/p90 16/max272，
变量 1..28 出现 184–272 次（高扇出，非低度）；精确出现签名等价类 0、互补类 0；
变量图 1 个连通分量、割点（桥梁变量）0。

**XOR/GF(2) 结构**：373 个完整 XOR 组（k=4 共 346 组 8 子句、k=3 共 27 组 4 子句），
共 2876 子句 = 65.57%，覆盖 401 变量；GF(2) 秩 373 一致，自由变量 = 28 且恰为变量 1..28，
pivot 29..401 均为 28 输入的仿射函数（3–22 项）。

**门层分解**（`compile_circuit.py`、`coverage_check.py`）：402..791 的 390 变量均唯一
解码为 2/3 输入布尔函数（2 输入 55、3 输入 335，forward deps=0）；`792 = 791 ∧ (¬84 ∨ 743)`
带单元 `[792]`；1510 条非 XOR 子句全部由门定义 + 792 覆盖，残余 0——公式等价于纯功能性
28 输入电路。CaDiCaL 模型逐变量比对：390 门、373 pivot 均 0 失配。

**搜索空间测量**：固定已知模型 28 输入 + 单位传播得全 792 赋值、unsatisfied=0；该模型
28 个单点翻转、378 个双点翻转全部 UNSAT。随机 28 位输入 2,000,000 个采样 0 命中
（95% 上界约 1.5e-6，`mdp_fast.exe`）；对编译电路做 2^28 精确枚举（`exact_enum.c`/
`exact_enum.exe`，`exact_enum.log`）得 3 解，密度 3/2^28≈1.12e-8，3 个输入补上单元
强制的 792=1 后对原始 CNF 逐条校验均 0 未满足。28 输入 DFS+单位传播升/降序分别为
640,147/320,065 与 577,903/288,945 节点/冲突、110s 未找到（`dfs_probe.py`）——单次
运行，受 110s 墙钟与机器负载影响，精确数不可复现，同机重跑落在同一量级（数十万节点），精确数随负载变化，
故只作量级参考。XOR-Gauss+子句传播 DPLL（无学习）7,825 节点/3,903 冲突、100s 未解出
（`gauss_probe.py`）——单次运行，同受 100s 墙钟与负载影响，精确数不可复现，同机重跑
落在同一量级（数千节点）。零空间保持局部搜索（`xor_probe.py`，固定 LCG 种子，500k 步上限，
`xor_probe_rerun.log`）在 470k 步仍有 7 条未满足、480k 步 43 条、500k 步终态 36 条，
全程最好 1 条未满足，未解出。可证明结构等价类 38 类 / 61 冗余变量，合并后求解不降
（原公式 17.6s；合并公式该次未跑完、未落盘具体超时值（`merge_test2.log` 只有原公式 17.64s），`merge_test2.py`/`merge_test2.log`）。

**对照求解器**：CaDiCaL153 18.04s、cadical195 18.62s、CryptoMiniSat 5.18.1（XOR
推理）1.57s；Glucose3 >60s、mergesat3 >40s（这两个 probe 只留下启动行/空日志，结论
来自当次交互运行，未落盘结果）。**在 5s/100k 预算内，唯一能把搜索压进预算的是 XOR
推理与 CDCL 学习的结合**；纯 CDCL（CaDiCaL 18s）也能解出，但超出本项预算。将其
做成 `src/local_search.mbt`/`src/types.mbt` 内的有界确定性预解等价于重写一个
XOR-CDCL 引擎（Gauss+无学习 DPLL 实测 100s 未解），超出本节点允许改动面且预解先于
CDCL 会波及其余 118 例。

**本内核基线**（`mdp-baseline-100k-5s.json`/`mdp-baseline-100k-60s.json`）：
`budget=100000,timeout=5s` → unknown、conflicts=81,345；`timeout=60s` → unknown、
conflicts=100,001（预算耗尽）、PAR-2=120s。未改代码，119 solved 保持 33、lost=0、
timeout=0，无回归。

**本轮无回归复跑与验收断言**：本节点未改 `src/`（`git diff 6bf9945..HEAD -- src/` 为
空）。119 验收断言（契约第 5 条采纳门槛 `solved>=34`、`lost=0`、`timeout==0`）属于
采纳路径；按第 6 条未达门槛即整体回退并写 no-change，该断言在 no-change 路径下预期
失败。本轮仍在主仓全量复跑 119（`budget=100000,timeout=5s`）：solved=33、lost=0、
timeout=0、PAR-2=876.18s（基线 873.99s，差异来自机器负载），计数与基线一致
（`full.json`/`full.log`）；对同一 `full.json` 执行该断言以退出码 1 失败
（`accept-assert.log`；Windows GBK 默认编码下先报 `UnicodeDecodeError`，加
`encoding='utf-8'` 后为 `AssertionError: solved=33 < 34`，两次退出码均为 1）。
结论：no-change。

**证据目录实际内容**（`_build/graph-evidence/N13/`）：

- 脚本/源码：`analyze_mdp.py`、`xor_probe.py`、`circuit_probe.py`、`compile_circuit.py`、
  `circuit_decode.py`、`coverage_check.py`、`decompose_probe.py`、`debug_decode.py`、
  `full_decode.py`、`dfs_probe.py`、`gauss_probe.py`、`merge_test.py`、`merge_test2.py`、
  `prop_probe.py`、`structural_hash.py`、`cone.py`、`mdp_fast.c`、`mdp_sig.c`、
  `mdp_sig2.c`、`exact_enum.c`。
- 编译产物：`mdp_fast.exe`、`mdp_sig.exe`、`mdp_sig2.exe`、`exact_enum.exe`。
- 数据：`structure.json`、`struct_classes.json`、`decompose.json`、`full_decode.json`、
  `circuit.txt`、`mdp-baseline-100k-5s.json`/`.log`/`.md`、`mdp-baseline-100k-60s.json`/
  `.log`/`.md`、`flip-budget-probe.md`、`evidence-summary.txt`、`xor_probe_rerun.json`。
- 日志：`circuit_probe.log`、`compile.log`、`crypto.log`（CryptoMiniSat 1.57s）、
  `decompose.log`、`dfs_probe.log`、`full_decode.log`、`full_decode2.log`、`gauss_probe.log`、
  `gauss_probe2.log`、`merge_test.log`、`merge_test2.log`、`neighbor_probe.log`、`sigs.log`、
  `sig2.log`、`var_defs.log`、`probe_cadical.log`、`probe_cadical195.log`、
  `probe_crypto.log`（pysat 无 cryptosat 的报错）、`probe_fixed.log`、`exact_enum.log`、
  `xor_probe_rerun.log`、`full.json`/`full.log`、`accept-assert.log`。
- 空日志/仅启动行：`decode.log`、`probe_mergesat3.log`、`probe_kissat404.log` 为 0 字节；
  `probe_glucose.log` 仅 `vars 792 clauses 4386` 与 `bootstrapped 0.00` 两行，无结果。
  外部求解器 probe 未保留对应脚本，只有上列日志。

## 28. XOR/Gauss 系列实验（N16–N18，no-change）

日期：2026-12-10。目标：关闭 `mdp-28-14-sat`（5s/100k 预算）。三节点均按契约第 5 条
保留默认关闭的实现并写 no-change；119 全量在每个节点均保持 solved=33、lost=0、
timeout=0。

**实现**（默认 `XOR_PROPAGATION_ENABLED=false`、`XOR_GAUSS_ENABLED=false`）：

- N16：完整奇偶类 XOR 组检测（同一变量集、2^(k-1) 条、parity 一致、k≤31）与组内
  GF(2) 单元传播；reason 复用该赋值下成为单元句的原 CNF 子句。
- N17：CDCL 内 `GaussMatrix`（13×UInt64 覆盖 792 变量）与解释子句：单元
  `(¬l₁∨…∨¬lₘ∨v)`、冲突 `(¬l₁∨…∨¬lₘ)`，来源行记录原方程集合，进入 1UIP。
- N18：批量重建（256 冲突间隔 + trail 代数失效）、解释子句按 (pivot,target,文字)
  去重、first_learnt 原句区边界、主元阻塞回退与断言。

**实测**（Windows native release，budget=100000，timeout=5s）：

| 配置 | 冲突数/5s | 结果 |
| --- | --- | --- |
| 基线（XOR 关闭） | 73,409 / 73,233 | UNKNOWN |
| N16 组内 XOR 传播 | 45,041 | UNKNOWN |
| N17 Gauss（每次传播后重建） | 27,393–27,585 | UNKNOWN |
| N18 批量重建 + 去重 | 27,137–27,361 | UNKNOWN |
| N18 100k 预算跑满 | 100,001（wall 6.3–7.3s） | UNKNOWN |

N18 计数：`rebuilds≈13.7k`、Gauss `units=32`、Gauss 冲突 `0`、Gauss 学习子句 `32`；
30s 时 93,985 冲突仍 UNKNOWN。外部参照：CaDiCaL 195 18.91s SAT（约 1.18M 冲突量级）、
PySAT CryptoMiniSat 1.63s SAT。

**归因**：局部 XOR 单元传播与 CNF watched 传播等价；本实现的 Gauss 在自由变量
（恰为 1..28）尚未大量赋值前无法从跨方程消元得到单变量行，实际只产生 32 个单元、
0 个冲突解释，对冲突效率没有可测贡献。要在 100k 冲突内解出，需要 CryptoMiniSat 级
的 XOR-CDCL 引擎（矩阵随搜索增量维护、XOR-aware 冲突分析与子句学习），超出当前内核
的改动面。默认关闭保证 119 行为不变。

证据：`_build/graph-evidence/N16/`、`N17/`、`N18/`（full.json、no-change.txt、
mdp/开关日志、测试与确定性日志），`.graph/evidence/N1{6,7,8}/`，以及
`_build/graph-evidence/audit-xor/report.md`（独立审计：无新 unsound 缺陷，列出启用前
需处理的项）。

## 29. N19 位并行电路预解（mdp 差距关闭（mdp-28-14-sat / -16-sat），35/119）

日期：2026-12-12。目标：在非证明路径上为“线性层 + 门层”电路型 CNF 增加确定性预解，关闭 5s/100k 预算下长期 UNKNOWN 的 `mdp-28-14-sat`，且不改变其余实例与证明路径行为。

**算法**（`src/circuit.mbt`，`solve_without_proof`（`src/types.mbt:148`）的非证明路径先尝试）：

- 检测：`xor.mbt` 的 `detect_xor_groups` 识别原 CNF 中的完整 XOR 组（同一变量集、2^(k-1) 条、parity 一致）；无 XOR 组直接返回 `None`。
- 线性层：各组按 GF(2) 行阶梯消元 + 反向消元（RREF），pivot 取每行最高列，得到每个 pivot 变量关于自由变量的仿射表达式；消元中出现 `0=1` 或残留 pivot 列即结构不成立。
- 结构过滤器：变量数 ≤1024、子句数 ≤20000、自由变量 ≤28、门支撑变量 ≤3、候选支撑 ≤16；根层 unit 子句与未被门覆盖的子句必须一致，变量必须全部被 pivot/自由变量/门覆盖，否则回退。
- 门解码：对每个非 pivot 变量，在编号更小的候选支撑上搜索 1–3 变量的唯一真值表（`circuit_covers` + `circuit_truth_table`）；门定义不唯一即回退。
- 位并行：自由变量按 0..2^f-1 顺序切成 64 路一组（低位 6 个自由变量对应 64 个 lane），pivot 用 64 位掩码 XOR 求值，门用 64 位 AND/OR/XOR/ANDN/ORN 求值；每轮先套用根层 unit 与其余子句的 lane 过滤器，再从存活 lane 构造完整模型。
- 模型复核：候选模型逐条交给 `satisfies` 复核，只有全部子句满足才返回 SAT；否则继续枚举或回退。枚举顺序、消元顺序与门支撑选择均固定，无随机性。
- 回退边界：预解自身墙钟上限 1s，并与调用方 deadline 取较小者；非 XOR、自由变量 >28、门不唯一或变量未覆盖、规模超限、超时均返回 `None`，静默回退既有局部搜索/CDCL。证明模式（`--drup` 等）不进入该路径，proof/drup/incremental/bounded 行为不变。

**实测**（Windows native release，`budget=100000`、`timeout=5s`、`repetitions=1`）：

- 119 固定集：solved=35（31 SAT / 4 UNSAT）、unknown=84、timeout=0、error=0、lost=0、PAR-2 854.79s、deterministic=35/35。
- 新增解：`mdp-28-14-sat` SAT，463.4ms（5 次复核 525–563ms）；`mdp-28-16-sat` SAT，310.2ms。
- 其余 117 例状态与 33 解基线完全一致；`mdp-28-14-unsat` 在 1s 预解上限后回退 CDCL，5s 口径仍为 UNKNOWN（与基线一致）。

**回退边界一览**：

| 条件 | 行为 |
| --- | --- |
| 无完整 XOR 组 / 消元出现 `0=1` | 返回 `None`，走局部搜索 + CDCL |
| 变量 >1024、子句 >20000 | 不进入预解 |
| 自由变量 >28（>2^28 赋值） | 不进入预解 |
| 门支撑 >3、候选 >16、门定义不唯一或变量未覆盖 | 不进入预解 |
| 预解超过 1s 或调用方 deadline 到期 | 立即停止，回退 CDCL |

**证据**：`_build/graph-evidence/N19/`（`full.json`/`full.log`：`instances=119 ... deterministic=35/35`；`mdp-run-1..3.out`；`full-prefix.json`；`test-native.log`/`test-wasm-gc.log`/`test-js.log`；`determinism.log`；`break.drup`/`steiner.drup`），以及 `.graph/evidence/N19/`。
